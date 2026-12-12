import Darwin
import Foundation
import Testing

@testable import DiskCore

struct ScannerTests {
    private let fs = FileManager.default

    private func temporaryDirectory() throws -> URL {
        let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fs.createDirectory(at: root, withIntermediateDirectories: false)
        return root
    }

    @Test func countsAllocatedBlocksOnceWithoutFollowingLinks() throws {
        let root = try temporaryDirectory()
        defer { try? fs.removeItem(at: root) }
        let folder = root.appendingPathComponent(".hidden")
        try fs.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appendingPathComponent("données 🔭")
        try Data(repeating: 7, count: 8193).write(to: file)
        #expect(truncate(file.path, 64 * 1024 * 1024) == 0)
        try fs.linkItem(at: file, to: folder.appendingPathComponent("link"))
        try fs.createSymbolicLink(at: folder.appendingPathComponent("cycle"), withDestinationURL: root)
        try Data().write(to: root.appendingPathComponent("empty"))

        var metadata = stat()
        #expect(lstat(file.path, &metadata) == 0)
        var progress: [(Int, Int64)] = []
        let node = try DiskScanner().scan(root) { count, bytes, _ in progress.append((count, bytes)) }
        #expect(node.bytes == metadata.st_blocks * 512)
        #expect(node.count == 4)
        #expect(node.skipped == 0)
        #expect(node.children.map(\.name) == [".hidden", "empty"])
        let files = try #require(node.children.first?.children)
        #expect(Set(files.map(\.name)) == ["données 🔭", "link"])
        #expect(files.map(\.bytes) == [node.bytes, 0])
        #expect(progress.last?.0 == node.count)
        #expect(progress.last?.1 == node.bytes)
    }

    @Test func summarizedFoldersKeepTotalsAndCanBeRescannedInFull() throws {
        let root = try temporaryDirectory()
        defer { try? fs.removeItem(at: root) }
        let dir = root.appendingPathComponent("build")
        try fs.createDirectory(at: dir, withIntermediateDirectories: false)
        for index in 0..<32 {
            try Data([1]).write(to: dir.appendingPathComponent(String(index)))
        }
        try Data(repeating: 1, count: 2_000_000).write(to: dir.appendingPathComponent("large"))
        let scan = try DiskScanner().scan(root) { _, _, _ in }
        let folder = try #require(scan.children.first)
        #expect(folder.children.count == 16)
        #expect(folder.children.first?.name == "large")
        #expect(folder.summarized == 17)
        #expect(folder.count == 33)
        let full = try DiskScanner().scan(dir) { _, _, _ in }
        #expect(full.summarized == 0)
        #expect(full.children.count == 33)
        #expect(full.bytes == scan.bytes)
        #expect(full.bytes == full.children.reduce(Int64(0)) { $0 + $1.bytes })
    }

    @Test func deepSummaryPreservesEntryCountsAndBytes() throws {
        let root = try temporaryDirectory()
        defer { try? fs.removeItem(at: root) }
        let nested = root.appendingPathComponent("a/b/c/d")
        try fs.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data([42]).write(to: nested.appendingPathComponent("tiny"))
        let scan = try DiskScanner(detailLimit: 2).scan(root) { _, _, _ in }
        let summary = try #require(scan.children.first?.children.first?.children.first?.children.first)
        #expect(summary.children.isEmpty)
        #expect(summary.summarized == 1)
        #expect(scan.count == 5)
        let full = try DiskScanner().scan(nested) { _, _, _ in }
        #expect(full.children.count == 1)
        #expect(full.bytes == scan.bytes)
    }

    @Test func failsOnMissingRootAndSupportsCancellation() throws {
        let root = try temporaryDirectory()
        defer { try? fs.removeItem(at: root) }
        #expect(throws: POSIXError.self) {
            try DiskScanner().scan(root.appendingPathComponent("missing")) { _, _, _ in }
        }
        let scanner = DiskScanner()
        #expect(throws: CancellationError.self) {
            try scanner.scan(root) { _, _, _ in scanner.cancel() }
        }
    }

    @Test func parallelBranchesShareHardLinksAndReportRootTotals() throws {
        let root = try temporaryDirectory()
        defer { try? fs.removeItem(at: root) }
        let original = root.appendingPathComponent("original")
        try Data(repeating: 1, count: 8192).write(to: original)
        for i in 0..<100 {
            let folder = root.appendingPathComponent("top-\(i % 4)/nested/branch-\(i)")
            try fs.createDirectory(at: folder, withIntermediateDirectories: true)
            try fs.linkItem(at: original, to: folder.appendingPathComponent("alias"))
            try Data(repeating: 2, count: 8192).write(to: folder.appendingPathComponent("data"))
        }
        var metadata = stat()
        #expect(lstat(original.path, &metadata) == 0)
        var snapshots = [[String: Int64]]()
        var counts = [Int]()
        let node = try DiskScanner().scan(root, preview: { snapshots.append($0) }) { count, _, _ in
            counts.append(count)
        }
        #expect(node.count == 309)
        #expect(node.skipped == 0)
        #expect(node.bytes == metadata.st_blocks * 512 * 101)
        #expect(counts.sorted() == counts)
        #expect(counts.last == node.count)
        #expect(snapshots.count >= 2)
        let final = try #require(snapshots.last)
        #expect(final == Dictionary(uniqueKeysWithValues: node.children.map { ($0.name, $0.bytes) }))
        for (a, b) in zip(snapshots, snapshots.dropFirst()) {
            #expect(a.allSatisfy { b[$0.key, default: 0] >= $0.value })
        }
    }

    @Test func cancellationDuringEnumerationDrainsWorkers() throws {
        let root = try temporaryDirectory()
        defer { try? fs.removeItem(at: root) }
        for i in 0..<30 {
            try fs.createDirectory(
                at: root.appendingPathComponent("branch-\(i)/nested"), withIntermediateDirectories: true)
        }
        let scanner = DiskScanner()
        #expect(throws: CancellationError.self) {
            try scanner.scan(root, preview: { _ in scanner.cancel() }) { _, _, _ in }
        }
    }

    @Test func deepBranchesReopenWithTinyDescriptorBudget() throws {
        let root = try temporaryDirectory()
        defer { try? fs.removeItem(at: root) }
        for i in 0..<10 {
            let folder = root.appendingPathComponent("branch-\(i)/nested/leaf")
            try fs.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data([1]).write(to: folder.appendingPathComponent("data"))
        }
        let normal = try DiskScanner().scan(root) { _, _, _ in }
        let limited = try DiskScanner(detailLimit: 100_000, descriptorLimit: 0).scan(root) { _, _, _ in }
        #expect(limited.skipped == 0)
        #expect(limited.bytes == normal.bytes)
        #expect(limited.count == 40)
    }

    @Test func localScanDoesNotDescendIntoSyncProviders() throws {
        let root = try temporaryDirectory()
        defer { try? fs.removeItem(at: root) }
        for relative in [
            "Users/Test/Library/CloudStorage/Provider/node_modules/dependency",
            "Users/Test/Library/Mobile Documents/Project",
            "Users/Test/Projects/CloudStorage/node_modules/dependency",
        ] {
            let dir = root.appendingPathComponent(relative)
            try fs.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data(repeating: 1, count: 4096).write(to: dir.appendingPathComponent("file"))
        }
        let local = try DiskScanner(
            detailLimit: 100_000, userRoots: [root.appendingPathComponent("Users").path]
        ).scan(root) { _, _, _ in }
        let hits = Lens.files.search(in: local, query: "file")
        #expect(hits.map(\.relativePath) == ["Users/Test/Projects/CloudStorage/node_modules/dependency/file"])
        #expect(local.cloudFolders.count == 2)
        #expect(local.skipped == 0)
        let all = try DiskScanner(
            detailLimit: 100_000, includeCloud: true, userRoots: [root.appendingPathComponent("Users").path]
        ).scan(root) { _, _, _ in }
        #expect(all.cloudFolders.isEmpty)
        #expect(Lens.files.search(in: all, query: "file").count == 3)
        let explicit = try DiskScanner().scan(root.appendingPathComponent("Users/Test/Library/CloudStorage"))
        { _, _, _ in }
        #expect(explicit.bytes > 0)
    }
}
