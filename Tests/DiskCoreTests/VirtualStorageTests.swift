import Darwin
import Foundation
import Testing

@testable import DiskCore

struct VirtualStorageTests {
    private let fs = FileManager.default

    @Test func deniedStorageRemainsDiscoverableAfterCompaction() throws {
        let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fs.removeItem(at: root) }
        let library = root.appendingPathComponent("Users/Example/Library")
        let groups = library.appendingPathComponent("Group Containers")
        let denied = groups.appendingPathComponent("TEAM.dev.orbstack")
        try fs.createDirectory(at: denied, withIntermediateDirectories: true)
        for i in 0..<24 {
            try Data([42]).write(to: library.appendingPathComponent("file\(i)"))
            try Data([42]).write(to: groups.appendingPathComponent("file\(i)"))
        }
        try fs.createDirectory(
            at: root.appendingPathComponent(".orbstack"), withIntermediateDirectories: false)
        #expect(chmod(denied.path, 0) == 0)
        defer { chmod(denied.path, 0o700) }
        let scan = try DiskScanner(detailLimit: 2).scan(root) { _, _, _ in }
        #expect(scan.skipped == 1)
        #expect(Lens.contents.search(in: scan, query: "orbstack").contains { $0.node.skipped == 1 })
        #expect(Lens.tools.search(in: scan, query: "orbstack").contains { $0.node.skipped == 1 })
        let hits = Lens.virtual.search(in: scan, query: "")
        #expect(hits.count == 1)
        #expect(hits.first?.diskLabel == "OrbStack")
        #expect(hits.first?.unmeasured == true)
    }

    @Test func sparseDiskSurvivesGroupingAndCache() throws {
        let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fs.removeItem(at: root) }
        let data = root.appendingPathComponent(
            "Users/Example/Library/Group Containers/TEAM.dev.orbstack/data")
        try fs.createDirectory(at: data, withIntermediateDirectories: true)
        let file = data.appendingPathComponent("data.img")
        try Data([42]).write(to: file)
        let length: Int64 = 8_000_000_000_000
        try #require(truncate(file.path, length) == 0)
        var info = stat()
        try #require(lstat(file.path, &info) == 0)
        let tree = try DiskScanner(detailLimit: 0).scan(root) { _, _, _ in }
        let store = SnapshotStore(directory: root.appendingPathComponent("cache"))
        try store.save(Snapshot(tree: tree, date: Date(), fullScan: Date(), cursor: nil), id: "disk")
        let loaded = try #require(store.load(id: "disk"))
        for scan in [tree, loaded.tree] {
            #expect(scan.bytes == info.st_blocks * 512)
            let hits = Lens.virtual.search(in: scan, query: "orbstack")
            #expect(hits.count == 1)
            let disk = try #require(hits.first)
            #expect(!disk.unmeasured)
            #expect(disk.node.name == "data.img")
            #expect(disk.node.logicalBytes == length)
            #expect(disk.node.bytes == scan.bytes)
            #expect(Lens.files.search(in: scan, query: "OrbStack").first?.node === disk.node)
            #expect(Lens.tools.search(in: scan, query: "OrbStack").first?.node.bytes == scan.bytes)
            let subtree = try #require(disk.chain.dropLast().last)
            #expect(
                Lens.virtual.search(in: subtree, query: "orb", ancestors: ["TEAM.dev.orbstack"]).count == 1)
        }
    }

    @Test func refreshRechecksAnInaccessibleContainerWithoutJournalEvents() throws {
        let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fs.removeItem(at: root) }
        let provider = root.appendingPathComponent("TEAM.dev.orbstack")
        try fs.createDirectory(at: provider, withIntermediateDirectories: true)
        let file = provider.appendingPathComponent("data.img")
        try Data(repeating: 1, count: 16384).write(to: file)
        try #require(chmod(provider.path, 0) == 0)
        defer { chmod(provider.path, 0o700) }
        let blocked = try DiskScanner().scan(root) { _, _, _ in }
        #expect(Lens.virtual.search(in: blocked, query: "").first?.unmeasured == true)
        try #require(chmod(provider.path, 0o700) == 0)
        let updated = try DiskScanner().scan(root, reusing: blocked, changes: []) { _, _, _ in }
        let disk = try #require(Lens.virtual.search(in: updated, query: "OrbStack").first)
        #expect(!disk.unmeasured)
        #expect(disk.node.bytes == updated.bytes && updated.bytes > 0)
    }

    @Test func blockedLocationsStayVisibleEvenWhenResultsAreCapped() {
        let blocked = DiskNode(name: "com.docker.docker", bytes: 0, isDirectory: true, skipped: 1)
        let measured = DiskNode(name: "studio.vhdx", bytes: 100, isDirectory: false)
        let root = DiskNode(
            name: "Drive", bytes: 100, isDirectory: true, children: [measured, blocked], skipped: 1)
        let first = Lens.virtual.search(in: root, query: "", limit: 1).first
        #expect(first?.diskLabel == "Docker Desktop")
        #expect(first?.unmeasured == true)
        #expect(Lens.virtual.search(in: root, query: "studio").first?.node === measured)
    }

    @Test func packagesAreCountedOnceAndRulesAreScoped() throws {
        func file(_ name: String) -> DiskNode { DiskNode(name: name, bytes: 100, isDirectory: false) }
        func folder(_ name: String, _ child: DiskNode) -> DiskNode {
            DiskNode(name: name, bytes: child.bytes, isDirectory: true, children: [child])
        }
        let packages = [
            folder("Dev.utm", file("disk.qcow2")), folder("Linux.vmwarevm", file("disk.vmdk")),
            folder("Windows.pvm", folder("disk.hdd", file("disk.hds"))),
            folder("Time.sparsebundle", file("band")), folder(".colima", file("diffdisk")),
            folder(".lima", file("basedisk")), file("Docker.raw"), file("Server.VHDX"),
            file("linux.vdi"), file("VM.QCOW2"), file("work.sparseimage"),
        ]
        let noise = [
            file("data.img"), file("photo.raw"), file("diffdisk"), file("basedisk"),
            folder(".orbstack", file("log")), folder("OrbStack.app", file("code")),
        ]
        let root = DiskNode(name: "Drive", bytes: 1700, isDirectory: true, children: packages + noise)
        let disks = Lens.virtual.search(in: root, query: "")
        #expect(disks.count == packages.count)
        #expect(disks.reduce(0) { $0 + $1.node.bytes } == 1100)
        #expect(Lens.virtual.search(in: root, query: "OrbStack").isEmpty)
        #expect(Lens.virtual.search(in: root, query: "colima").first?.node.name == "diffdisk")
        #expect(Lens.virtual.search(in: root, query: "", cancelled: { true }).isEmpty)
        #expect(Lens.virtual.search(in: root, query: "", limit: 4).count == 4)
    }
}
