import CoreServices
import Darwin
import Foundation

public struct ChangeCursor: Codable, Sendable, Equatable {
    public let uuid: String
    public let id: UInt64

    public init(uuid: String, id: UInt64) {
        self.uuid = uuid
        self.id = id
    }
}

/// Reads Apple's per-device journal. A cursor must be taken *before* scanning
/// and committed with the completed tree. This deliberately overlaps work so
/// a change made during the scan is considered again at the next refresh.
public enum Journal {
    public static func cursor(for root: URL) -> ChangeCursor? {
        guard let volume = Volume(root) else { return nil }
        let id = FSEventsGetLastEventIdForDeviceBeforeTime(volume.device, Date().timeIntervalSince1970)
        guard id != 0, id != UInt64.max else { return nil }
        return ChangeCursor(uuid: volume.uuid, id: id)
    }

    /// Directory events are invalidations, not a list of file operations.
    /// Re-read each affected directory, including newly discovered subtrees.
    /// An empty path identifies the scan root. nil requires a fresh scan.
    public static func changedDirectories(
        under root: URL, since cursor: ChangeCursor, cancelled: () -> Bool
    ) -> [String]? {
        guard !cancelled(), cursor.id > 0, let volume = Volume(root),
            volume.uuid == cursor.uuid, cursor.id <= FSEventsGetCurrentEventId()
        else { return nil }

        let history = History(prefix: volume.prefix)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(history).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                _ = Unmanaged<History>.fromOpaque(info).retain()
                return info
            },
            release: { info in
                if let info { Unmanaged<History>.fromOpaque(info).release() }
            }, copyDescription: nil)
        let queue = DispatchQueue(label: "Orbit.journal")
        // FullHistory replays overlapping events near the resume marker.
        guard
            let stream = FSEventStreamCreateRelativeToDevice(
                nil, History.callback, &context, volume.device, [volume.prefix] as CFArray,
                cursor.id, 0.05, UInt32(kFSEventStreamCreateFlagFullHistory)
            )
        else { return nil }
        FSEventStreamSetDispatchQueue(stream, queue)
        defer {
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
        guard FSEventStreamStart(stream) else { return nil }
        defer { FSEventStreamStop(stream) }

        let deadline = DispatchTime.now() + 5
        while history.ready.wait(timeout: .now() + .milliseconds(50)) == .timedOut {
            if cancelled() || DispatchTime.now() >= deadline { return nil }
        }
        guard !cancelled(), volume == Volume(root) else { return nil }
        return queue.sync { history.finished ? history.paths.sorted() : nil }
    }

    private struct Volume: Equatable {
        let device: dev_t
        let uuid: String
        let prefix: String

        init?(_ root: URL) {
            guard root.isFileURL else { return nil }
            // Foundation shortens /private/tmp to /tmp. Journal paths retain /private.
            guard let resolved = realpath(root.path, nil) else { return nil }
            defer { free(resolved) }
            guard let path = String(validatingCString: resolved) else { return nil }
            var fs = statfs()
            guard statfs(path, &fs) == 0 else { return nil }
            device = fs.f_fsid.val.0
            guard device != 0, let identity = FSEventsCopyUUIDForDevice(device) else { return nil }
            uuid = CFUUIDCreateString(nil, identity) as String
            let mount = withUnsafeBytes(of: &fs.f_mntonname) {
                String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
            }
            // Data events are volume-relative even for paths reached via
            // firmlinks, e.g. /Users and /private on the startup disk.
            if path == mount || path.hasPrefix(mount + "/") {
                prefix = String(path.dropFirst(mount.count).drop(while: { $0 == "/" }))
            } else if mount == "/" || mount == "/System/Volumes/Data" {
                prefix = String(path.drop(while: { $0 == "/" }))
            } else {
                return nil
            }
        }
    }

    // Mutations occur only on the stream's serial delivery queue. A retained
    // stream context keeps the callback safe through timeout and invalidation.
    private final class History {
        let prefix: String
        let ready = DispatchSemaphore(value: 0)
        var paths = Set<String>()
        var finished = false
        var failed = false

        init(prefix: String) { self.prefix = prefix }

        static let invalid = UInt32(
            kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagEventIdsWrapped
                | kFSEventStreamEventFlagRootChanged | kFSEventStreamEventFlagMount
                | kFSEventStreamEventFlagUnmount)

        static let callback: FSEventStreamCallback = { _, info, count, raw, flags, _ in
            guard let info else { return }
            let history = Unmanaged<History>.fromOpaque(info).takeUnretainedValue()
            let paths = raw.assumingMemoryBound(to: UnsafePointer<CChar>?.self)
            guard !history.failed, !history.finished else { return }
            for i in 0..<count {
                if flags[i] & invalid != 0 {
                    history.failed = true
                } else if flags[i] & UInt32(kFSEventStreamEventFlagHistoryDone) != 0 {
                    history.finished = true
                } else if let path = paths[i], let value = String(validatingCString: path) {
                    history.record(value)
                } else {
                    history.failed = true
                }
                if history.failed || history.finished {
                    history.ready.signal()
                    return
                }
            }
        }

        func record(_ path: String) {
            let parts = path.split(separator: "/")
            guard !parts.contains("."), !parts.contains("..") else {
                failed = true
                return
            }
            let value = parts.joined(separator: "/")
            if prefix.isEmpty {
                paths.insert(value)
            } else if value == prefix {
                paths.insert("")
            } else if value.hasPrefix(prefix + "/") {
                paths.insert(String(value.dropFirst(prefix.count + 1)))
            } else if prefix.hasPrefix(value + "/") || value.isEmpty {
                paths.insert("")
            }
            if paths.count > 65_536 { failed = true }
        }
    }
}
