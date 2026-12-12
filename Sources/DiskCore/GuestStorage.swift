import Darwin
import Foundation

/// Only inspect known regular files on the host. The guest mount and the
/// legacy symlink aren't additional allocations.
public enum GuestStorage {
    static let names = ["data.img.raw", "data.img"]
    static let containerName = "HUAQ24HBR6.dev.orbstack"
    public static var directory: URL {
        URL.homeDirectory.appendingPathComponent(
            "Library/Group Containers/\(containerName)/data", isDirectory: true)
    }

    private static func metadata(_ url: URL) throws -> stat {
        var info = stat()
        guard lstat(url.path, &info) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        return info
    }

    public static func measuredBytes(at image: URL) throws -> Int64 {
        try imageNode(image, device: nil).bytes
    }

    private static func imageNode(_ url: URL, device: dev_t?) throws -> DiskNode {
        guard url.isFileURL, names.contains(url.lastPathComponent) else { throw POSIXError(.EINVAL) }
        let info = try metadata(url)
        guard info.st_mode & S_IFMT == S_IFREG, info.st_blocks >= 0, info.st_blocks <= Int64.max / 512,
            device == nil || (device == info.st_dev && info.st_nlink == 1)
        else { throw POSIXError(.EINVAL) }
        let bytes = info.st_blocks * 512
        return DiskNode(
            name: url.lastPathComponent, bytes: bytes, isDirectory: false,
            logicalBytes: info.st_size > bytes && info.st_size - bytes >= 1_000_000 ? info.st_size : nil)
    }

    public static func measure(in folder: URL = directory, device: dev_t? = nil) throws -> DiskNode {
        guard folder.isFileURL else { throw POSIXError(.EINVAL) }
        for parent in [folder.deletingLastPathComponent(), folder] {
            let info = try metadata(parent)
            guard info.st_mode & S_IFMT == S_IFDIR, device == nil || device == info.st_dev
            else { throw POSIXError(.EINVAL) }
        }
        for name in names {
            do {
                return try imageNode(folder.appendingPathComponent(name, isDirectory: false), device: device)
            } catch POSIXError.ENOENT { continue }
        }
        throw POSIXError(.ENOENT)
    }

    /// Only match the user's own default storage on the startup drive.
    public static func isContainer(_ url: URL, home: URL = .homeDirectory) -> Bool {
        let expected = home.appendingPathComponent(
            "Library/Group Containers/\(containerName)", isDirectory: true
        ).path
        return url.path == expected || url.path == "/System/Volumes/Data" + expected
    }

    public static func savedBytes(in tree: DiskNode, image: URL? = nil) -> Int64? {
        var node = tree
        let parent = image?.deletingLastPathComponent() ?? directory
        for part in parent.pathComponents.dropFirst() {
            guard let child = node.children.first(where: { $0.name == part }) else { return nil }
            node = child
        }
        for name in image.map({ [$0.lastPathComponent] }) ?? names {
            if let child = node.children.first(where: {
                $0.name == name && !$0.isDirectory && $0.skipped == 0
            }) {
                return child.bytes
            }
        }
        return nil
    }
}
