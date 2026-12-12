import AppKit
import Testing

@testable import DiskCore

struct VolumeTests {
    @Test func startupDiskAndCapacity() throws {
        let disks = VolumeMonitor.volumes()
        let first = try #require(disks.first)
        let data = "/System/Volumes/Data"
        let expected = FileManager.default.fileExists(atPath: data) ? data : "/"
        #expect(first.url.path == expected)
        #expect(disks.filter { $0.url.path == expected }.count == 1)
        #expect(Set(disks.map(\.id)).count == disks.count)
        #expect(
            disks.filter { !$0.isGuest }.allSatisfy { $0.total > 0 && $0.free >= 0 && $0.free <= $0.total })
    }

    @Test func mountedOrbStackIsListedSeparately() throws {
        // Optional live check on a Mac running OrbStack. Never launches it.
        guard ProcessInfo.processInfo.environment["ORBIT_EXPECT_ORBSTACK"] == "1" else { return }
        let volumes = VolumeMonitor.volumes()
        let orb = try #require(volumes.first { $0.isGuest && $0.name == "OrbStack" })
        #expect(volumes.first != orb)
    }

    @Test func onlyOrbStackNFSIsRecognizedAndUnusableStatisticsAreSafe() throws {
        func mount(_ source: String = "OrbStack:/OrbStack", _ type: String = "nfs", _ blocks: UInt64 = 2048)
            -> DiskVolume?
        {
            DiskVolume.guest(
                source: source, type: type, path: "/Example/OrbStack", blocks: blocks, free: 256,
                blockSize: 512)
        }
        let disk = try #require(mount())
        #expect(disk.isGuest && disk.name == "OrbStack")
        #expect(disk.total == 1_048_576 && disk.free == 131_072)
        #expect(mount("server:/OrbStack") == nil)
        #expect(mount("OrbStack:/OrbStack", "smbfs") == nil)
        #expect(mount("OrbStack:/OrbStack", "nfs", UInt64.max)?.total == 0)
        #expect(mount("OrbStack:/OrbStack", "nfs", 1)?.total == 0)
    }

    @Test func imageMeasurementHandlesSparseAndBlockedImages() throws {
        let fs = FileManager.default
        let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fs.removeItem(at: root) }
        try fs.createDirectory(at: root, withIntermediateDirectories: true)
        let image = root.appendingPathComponent("data.img")
        try Data([1]).write(to: image)
        try #require(truncate(image.path, 1_000_000_000) == 0)
        let size = try GuestStorage.measuredBytes(at: image)
        let tree = try DiskScanner().scan(root) { _, _, _ in }
        #expect(size > 0 && size == tree.bytes && size < 1_000_000_000)
        #expect(GuestStorage.savedBytes(in: tree, image: URL(fileURLWithPath: "/data.img")) == size)
        #expect(GuestStorage.savedBytes(in: tree, image: URL(fileURLWithPath: "/other/data.img")) == nil)
        try #require(chmod(root.path, 0) == 0)
        defer { chmod(root.path, 0o700) }
        #expect(throws: POSIXError.self) { try GuestStorage.measuredBytes(at: image) }
        try #require(chmod(root.path, 0o700) == 0)
        try fs.removeItem(at: image)
        try fs.createSymbolicLink(at: image, withDestinationURL: root)
        #expect(throws: POSIXError.self) { try GuestStorage.measuredBytes(at: image) }
    }

    @Test func rawImageIsIdentifiedWithOrWithoutLegacyAlias() throws {
        let fs = FileManager.default
        let root = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fs.removeItem(at: root) }
        let data = root.appendingPathComponent("Library/Group Containers/HUAQ24HBR6.dev.orbstack/data")
        try fs.createDirectory(at: data, withIntermediateDirectories: true)
        let file = data.appendingPathComponent("data.img.raw")
        let alias = data.appendingPathComponent("data.img")
        try Data(repeating: 1, count: 16384).write(to: file)
        try #require(truncate(file.path, 32_000_000) == 0)
        for linked in [false, true] {
            if linked { try fs.createSymbolicLink(at: alias, withDestinationURL: file) }
            let scan = try DiskScanner().scan(root) { _, _, _ in }
            let hits = Lens.virtual.search(in: scan, query: "OrbStack")
            #expect(hits.count == 1)
            #expect(hits.first?.node.bytes == scan.bytes)
            #expect(scan.bytes > 0 && scan.bytes < 32_000_000)
            #expect((try? GuestStorage.measuredBytes(at: file)) == scan.bytes)
            #expect(try GuestStorage.measure(in: data).bytes == scan.bytes)
            #expect(
                GuestStorage.savedBytes(
                    in: scan,
                    image: URL(
                        fileURLWithPath: "/Library/Group Containers/HUAQ24HBR6.dev.orbstack/data/data.img.raw"
                    )) == scan.bytes)
        }
    }

    @Test func knownAllocationCountsOnceWhenFolderListingIsUnavailable() throws {
        let fs = FileManager.default
        let home = fs.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fs.removeItem(at: home) }
        let container = home.appendingPathComponent("Library/Group Containers/HUAQ24HBR6.dev.orbstack")
        let data = container.appendingPathComponent("data")
        try fs.createDirectory(at: data, withIntermediateDirectories: true)
        let file = data.appendingPathComponent("data.img.raw")
        try Data(repeating: 42, count: 16384).write(to: file)
        let expected = try GuestStorage.measure(in: data).bytes
        for protected in [container, data] {
            try #require(chmod(protected.path, 0o111) == 0)
            defer { chmod(protected.path, 0o700) }
            var finalBytes: Int64 = 0
            let scan = try DiskScanner(detailLimit: 0, home: home).scan(home) { _, bytes, _ in
                finalBytes = bytes
            }
            #expect(scan.bytes == expected && finalBytes == expected)
            #expect(scan.skipped == 1)
            #expect(Lens.virtual.search(in: scan, query: "OrbStack").map { $0.node.bytes } == [expected])
            let other = try DiskScanner().scan(home) { _, _, _ in }
            #expect(other.bytes == 0)
            try #require(chmod(protected.path, 0o700) == 0)
            let fresh = try DiskScanner(detailLimit: 0, home: home).scan(home, reusing: scan, changes: []) {
                _, _, _ in
            }
            #expect(fresh.bytes == expected && fresh.skipped == 0)
        }
        try fs.removeItem(at: file)
        try fs.createSymbolicLink(at: file, withDestinationURL: home)
        #expect(throws: POSIXError.self) { try GuestStorage.measure(in: data) }
    }

    @Test @MainActor func mountChangesStopAfterRelease() {
        let center = NotificationCenter()
        var calls = 0
        let signal = { center.post(name: NSWorkspace.didMountNotification, object: nil) }
        do {
            let monitor = VolumeMonitor(center: center) { calls += 1 }
            withExtendedLifetime(monitor) {
                signal()
                center.post(name: NSWorkspace.didUnmountNotification, object: nil)
                center.post(name: NSWorkspace.didRenameVolumeNotification, object: nil)
            }
        }
        #expect(calls == 3)
        signal()
        #expect(calls == 3)
    }
}
