import Foundation
import Testing

@testable import DiskCore

struct RefreshTests {
    @Test func savedResultsSurviveCancellationAndRecoverFromMissingHistory() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let root = dir.appendingPathComponent("data")
        let store = SnapshotStore(directory: dir.appendingPathComponent("cache"))
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        try Data([1]).write(to: root.appendingPathComponent("small"))
        let first = try DiskScanner().scan(root) { _, _, _ in }
        let date = Date(timeIntervalSinceNow: -100)
        try store.save(Snapshot(tree: first, date: date, fullScan: date, cursor: nil), id: "drive")
        let worker = DiskScanner()
        #expect(throws: CancellationError.self) {
            try Refresh.run(
                worker: worker, url: root, key: "drive", memory: nil, store: store, force: false,
                restore: { _ in worker.cancel() }, phase: { _ in }, preview: { _ in },
                progress: { _, _, _ in })
        }
        #expect(store.load(id: "drive")?.date == date)
        try Data(repeating: 2, count: 8000).write(to: root.appendingPathComponent("large"))
        var restored = false
        let next = try Refresh.run(
            worker: DiskScanner(), url: root, key: "drive", memory: nil, store: store,
            force: false, restore: { restored = $0.tree.count == 1 }, phase: { _ in }, preview: { _ in },
            progress: { _, _, _ in })
        #expect(restored && !next.incremental && !next.saveFailed)
        #expect(next.previous?.tree.count == 1)
        #expect(store.load(id: "drive")?.tree.count == 2)
        #expect(next.snapshot.fullScan == next.snapshot.date)
    }
    @Test func clearingWhileScanIsRunningBlocksLateWrites() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = SnapshotStore(directory: dir, allowWrite: { false })
        let snap = Snapshot(
            tree: DiskNode(name: "root", bytes: 0, isDirectory: true), date: Date(), fullScan: Date(),
            cursor: nil)
        #expect(throws: CancellationError.self) { try store.save(snap, id: "test") }
        #expect(store.load(id: "test") == nil)
    }

    @Test(.enabled(if: Journal.cursor(for: URL(fileURLWithPath: "/private/tmp")) != nil, "Requires FSEvents"))
    func refreshAcrossLaunchesWithRealJournal() throws {
        let fm = FileManager.default
        let dir = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(UUID().uuidString)
        let root = dir.appendingPathComponent("tree")
        let sub = root.appendingPathComponent("project")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        let store = SnapshotStore(directory: dir.appendingPathComponent("cache"))
        func launch(_ force: Bool = false) throws -> Refresh {
            try Refresh.run(
                worker: DiskScanner(), url: root, key: "drive", memory: nil, store: store,
                force: force, restore: { _ in }, phase: { _ in }, preview: { _ in }, progress: { _, _, _ in })
        }
        let first = try launch()
        #expect(!first.incremental)
        try Data(repeating: 3, count: 12000).write(to: sub.appendingPathComponent("new"))
        let cursor = try #require(first.snapshot.cursor)
        for _ in 0..<20 {
            if Journal.changedDirectories(under: root, since: cursor, cancelled: { false })?.contains(
                "project") == true
            {
                break
            }
            Thread.sleep(forTimeInterval: 0.1)
        }
        let next = try launch()
        let fresh = try launch(true)
        #expect(next.incremental && !fresh.incremental)
        #expect(next.snapshot.tree.bytes > 0)
        #expect(next.snapshot.tree.bytes == fresh.snapshot.tree.bytes)
        #expect(next.snapshot.tree.count == fresh.snapshot.tree.count)
    }
}
