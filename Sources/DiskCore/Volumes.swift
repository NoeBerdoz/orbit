import AppKit
import Darwin

public struct DiskVolume: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let url: URL
    public let total: Int64
    public let free: Int64
    public let isInternal: Bool
    public let isGuest: Bool

    public init(
        id: String, name: String, url: URL, total: Int64, free: Int64, isInternal: Bool, isGuest: Bool = false
    ) {
        self.id = id
        self.name = name
        self.url = url
        self.total = total
        self.free = free
        self.isInternal = isInternal
        self.isGuest = isGuest
    }

    // Cached virtual capacity belongs to the guest filesystem only.
    static func guest(
        source: String, type: String, path: String, blocks: UInt64, free: UInt64,
        blockSize: UInt32
    ) -> DiskVolume? {
        guard type == "nfs", source == "OrbStack:/OrbStack", path.hasPrefix("/"), path != "/" else {
            return nil
        }
        let factor = UInt64(blockSize)
        let valid = factor > 0 && free <= blocks && blocks <= UInt64(Int64.max) / max(1, factor)
        return DiskVolume(
            id: "guest:" + path, name: "OrbStack",
            url: URL(fileURLWithPath: path, isDirectory: true),
            total: valid ? Int64(blocks * factor) : 0,
            free: valid ? Int64(free * factor) : 0, isInternal: false, isGuest: true)
    }
}

public final class VolumeMonitor {
    private let center: NotificationCenter
    private let observers: [NSObjectProtocol]

    public convenience init(onChange: @escaping () -> Void) {
        self.init(center: NSWorkspace.shared.notificationCenter, onChange: onChange)
    }

    init(center: NotificationCenter, onChange: @escaping () -> Void) {
        self.center = center
        let changes = [
            NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification,
            NSWorkspace.didRenameVolumeNotification,
        ]
        observers = changes.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in onChange() }
        }
    }

    deinit {
        for observer in observers { center.removeObserver(observer) }
    }

    public static func volumes() -> [DiskVolume] {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeUUIDStringKey, .volumeIsInternalKey,
            .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
        ]
        let (paths, guests) = mountedVolumes()
        let dataPath = "/System/Volumes/Data"
        let local = paths.compactMap { path -> DiskVolume? in
            let mount = URL(fileURLWithPath: path, isDirectory: true)
            guard let values = try? mount.resourceValues(forKeys: keys),
                let total = values.volumeTotalCapacity, total > 0,
                let available = values.volumeAvailableCapacity
            else { return nil }

            // The startup disk presents one name and shared capacity, but its writable
            // files reside on a separate mount. A single-device walk must start there.
            let startup = path == "/"
            let root =
                startup && FileManager.default.fileExists(atPath: dataPath)
                ? URL(fileURLWithPath: dataPath, isDirectory: true) : mount
            return DiskVolume(
                id: (values.volumeUUIDString ?? "") + path,
                name: values.volumeName ?? (startup ? "Startup disk" : mount.lastPathComponent),
                url: root, total: Int64(total), free: Int64(max(0, min(total, available))),
                isInternal: values.volumeIsInternal ?? startup
            )
        }
        return local + guests
    }

    // Cached mount names only. Reporting must not query capacity on unrelated drives.
    static func guestMounts() -> [DiskVolume] { mountedVolumes().1 }

    // Filter remote mounts before requesting any resource values. Probing a
    // disconnected network share can block the calling thread for minutes.
    private static func mountedVolumes() -> ([String], [DiskVolume]) {
        var mounts: UnsafeMutablePointer<statfs>?
        let count = getmntinfo_r_np(&mounts, MNT_NOWAIT)
        guard count > 0, let mounts else { return (["/"], []) }
        defer { free(mounts) }
        var paths = ["/"]
        var guests = [DiskVolume]()
        func string<T>(_ field: inout T) -> String {
            withUnsafeBytes(of: &field) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        }
        for index in 0..<Int(count) {
            var volume = mounts[index]
            let path = string(&volume.f_mntonname)
            if volume.f_flags & UInt32(MNT_LOCAL) == 0 {
                if let guest = DiskVolume.guest(
                    source: string(&volume.f_mntfromname),
                    type: string(&volume.f_fstypename), path: path, blocks: volume.f_blocks,
                    free: volume.f_bfree, blockSize: volume.f_bsize),
                    !guests.contains(where: { $0.id == guest.id })
                {
                    guests.append(guest)
                }
                continue
            }
            guard volume.f_flags & UInt32(MNT_DONTBROWSE) == 0 else { continue }
            if !paths.contains(path) { paths.append(path) }
        }
        return (paths, guests)
    }
}
