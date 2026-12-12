import Foundation
import Testing

@testable import DiskCore

struct SnapshotTests {
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var cache: SnapshotStore { SnapshotStore(directory: dir) }
    private let fs = FileManager.default

    private func fixture(name: String = "archive 💿", cloud: String = "/Users/Test/Library/CloudStorage")
        -> Snapshot
    {
        let leaf = DiskNode(name: name, bytes: 1024, isDirectory: false, containsHardLinks: true, inode: 777)
        let root = DiskNode(
            name: "Drive", bytes: 2048, isDirectory: true, children: [leaf], count: 8,
            skipped: 1, summarized: 3, cloudFolders: [cloud], containsHardLinks: true, inode: UInt64.max)
        return Snapshot(
            tree: root, date: Date(), fullScan: Date(timeIntervalSince1970: 1_700_000_000),
            cursor: ChangeCursor(uuid: "A", id: UInt64.max))
    }

    @Test func roundTripAndPrivatePermissions() throws {
        defer { try? fs.removeItem(at: dir) }
        let id = "../private volume/.."
        let original = fixture()
        try cache.save(original, id: id)
        let saved = try #require(cache.load(id: id))
        #expect(saved.date == original.date)
        #expect(saved.fullScan == original.fullScan)
        #expect(saved.cursor == original.cursor)
        #expect(saved.tree.name == "Drive")
        #expect(saved.tree.bytes == original.tree.bytes)
        #expect(saved.tree.inode == UInt64.max)
        #expect(saved.tree.count == 8)
        #expect(saved.tree.skipped == 1)
        #expect(saved.tree.summarized == 3)
        #expect(saved.tree.cloudFolders == original.tree.cloudFolders)
        #expect(saved.tree.containsHardLinks)
        let file = try #require(saved.tree.children.first)
        #expect(file.name == "archive 💿")
        #expect(file.inode == 777)
        #expect(file.containsHardLinks)
        #expect(!file.isDirectory)
        #expect(cache.load(id: "other") == nil)

        let paths = try fs.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)
        #expect(paths.count == 1)
        let path = try #require(paths.first)
        #expect(!path.lastPathComponent.contains("private"))
        let attrs = try fs.attributesOfItem(atPath: path.path)
        let dirAttrs = try fs.attributesOfItem(atPath: dir.path)
        #expect(attrs[.posixPermissions] as? Int == 0o600)
        #expect(dirAttrs[.posixPermissions] as? Int == 0o700)
    }

    @Test func rejectsCorruptionAndInvalidPaths() throws {
        defer { try? fs.removeItem(at: dir) }
        let id = "root"
        try cache.save(fixture(), id: id)
        let path = try #require(try fs.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first)
        var bytes = try Data(contentsOf: path)
        bytes[bytes.count / 2] ^= 0x01
        try bytes.write(to: path)
        #expect(cache.load(id: id) == nil)
        try bytes.prefix(4).write(to: path)
        #expect(cache.load(id: id) == nil)
        for name in ["", ".", "..", "bad/name", "nul\0byte"] {
            try cache.save(fixture(name: name), id: id)
            #expect(cache.load(id: id) == nil)
        }
        try cache.save(fixture(cloud: "/Users/../Library/CloudStorage"), id: id)
        #expect(cache.load(id: id) == nil)
    }

    @Test func atomicReplacementAndClearKeepUnrelatedFiles() throws {
        defer { try? fs.removeItem(at: dir) }
        try cache.clear()
        try cache.save(fixture(), id: "one")
        let minimal = Snapshot(
            tree: DiskNode(name: "empty", bytes: 0, isDirectory: true), date: Date(), fullScan: Date(),
            cursor: nil)
        try cache.save(minimal, id: "one")
        try cache.save(fixture(), id: "two")
        #expect(cache.load(id: "one")?.tree.name == "empty")
        #expect(cache.load(id: "one")?.cursor == nil)
        let unrelated = dir.appendingPathComponent("leave-me.orbit")
        try Data([1]).write(to: unrelated)
        try cache.clear()
        #expect(cache.load(id: "one") == nil)
        #expect(cache.load(id: "two") == nil)
        #expect(try fs.contentsOfDirectory(atPath: dir.path) == ["leave-me.orbit"])
    }
}
