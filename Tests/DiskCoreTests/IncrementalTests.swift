import Foundation
import Testing

@testable import DiskCore

struct IncrementalTests {
    private let fs = FileManager.default

    @Test func changesReuseOnlyUnmodifiedBranches() throws {
        let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fs.removeItem(at: root) }
        func item(_ name: String) -> URL { root.appendingPathComponent(name) }
        for dir in ["stable", "edit/a", "remove", "replace", "related", "cloud"] {
            try fs.createDirectory(at: item(dir), withIntermediateDirectories: true)
            try Data([3]).write(to: item(dir + "/file"))
        }
        try fs.linkItem(at: item("related/file"), to: item("edit/a/link"))
        let initial = try DiskScanner().scan(root) { _, _, _ in }
        #expect(initial.containsHardLinks)
        try fs.removeItem(at: item("remove"))
        try fs.moveItem(at: item("replace"), to: item("moved"))
        try fs.createDirectory(at: item("replace"), withIntermediateDirectories: false)
        try Data(repeating: 1, count: 27_000).write(to: item("replace/replaced"))
        try Data(repeating: 2, count: 32_000).write(to: item("edit/a/file"))
        try fs.removeItem(at: item("edit/a/link"))
        try fs.removeItem(at: item("cloud"))
        try fs.createSymbolicLink(at: item("cloud"), withDestinationURL: item("stable"))
        let updated = try DiskScanner().scan(
            root, reusing: initial, changes: ["", "EDIT/a", "../../unrelated"]
        ) { _, _, _ in }
        let full = try DiskScanner().scan(root) { _, _, _ in }
        #expect(updated.bytes == full.bytes)
        #expect(updated.count == full.count)
        #expect(updated.skipped == full.skipped)
        #expect(updated.children.map(\.name) == full.children.map(\.name))
        #expect(updated.children.map(\.bytes) == full.children.map(\.bytes))
        #expect(!updated.containsHardLinks)
        #expect(
            updated.children.first { $0.name == "stable" } === initial.children.first { $0.name == "stable" })
        #expect(
            updated.children.first { $0.name == "replace" }
                !== initial.children.first { $0.name == "replace" })
        let fallback = try DiskScanner().scan(root, reusing: updated, changes: nil) { _, _, _ in }
        #expect(fallback.children.first !== updated.children.first)
    }

    @Test func summaryStillCountsUnretainedChanges() throws {
        let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fs.removeItem(at: root) }
        for i in 0..<50 {
            try fs.createDirectory(
                at: root.appendingPathComponent("nested/dir-\(i)"), withIntermediateDirectories: true)
        }
        let initial = try DiskScanner().scan(root) { _, _, _ in }
        #expect(initial.children.first?.summarized == 34)
        try Data(repeating: 42, count: 65536).write(to: root.appendingPathComponent("nested/dir-49/item"))
        let updated = try DiskScanner().scan(root, reusing: initial, changes: ["nested/dir-49"]) { _, _, _ in
        }
        let full = try DiskScanner().scan(root) { _, _, _ in }
        #expect(updated.bytes == full.bytes && updated.bytes > 0)
        #expect(updated.count == full.count)
        #expect(updated.children.first?.children.first?.name == "dir-49")
    }
}

@Test func changesShowAddedShrunkAndRemovedWithoutInventingGroupedEntries() {
    func file(_ name: String, _ size: Int64) -> DiskNode {
        DiskNode(name: name, bytes: size, isDirectory: false)
    }
    func root(_ children: [DiskNode], _ grouped: Int = 0) -> DiskNode {
        DiskNode(name: "root", bytes: 100, isDirectory: true, children: children, summarized: grouped)
    }
    let a = [file("old", 40), file("shrank", 30), file("same", 5)]
    let b = [file("new", 60), file("shrank", 20), file("same", 5)]
    #expect(SizeChange.compare(root(a), root(b)).map(\.delta) == [60, -40, -10])
    #expect(SizeChange.compare(root(a, 3), root(b, 4)).map(\.id) == ["shrank"])
    #expect(SizeChange.compare(root(a), root(b), query: "NEW").map(\.delta) == [60])
}
