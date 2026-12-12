import CryptoKit
import Darwin
import Foundation

public struct Snapshot: Sendable {
    public let tree: DiskNode
    public let date: Date
    public let fullScan: Date
    public let cursor: ChangeCursor?

    public init(tree: DiskNode, date: Date, fullScan: Date, cursor: ChangeCursor?) {
        self.tree = tree
        self.date = date
        self.fullScan = fullScan
        self.cursor = cursor
    }
}

/// A disposable, user-private cache. Failure to verify a snapshot is a cache miss.
/// No file contents, unbounded history, or volume names in filenames.
public struct SnapshotStore: Sendable {
    public let directory: URL
    fileprivate static let maxNodes = 3_000_000
    private static let maxFile = 96 * 1024 * 1024
    private static let maxTotal = 192 * 1024 * 1024
    private static let magic: [UInt8] = Array("ORBIT".utf8) + [2]

    private let allowWrite: @Sendable () -> Bool

    public init(directory: URL? = nil, allowWrite: @escaping @Sendable () -> Bool = { true }) {
        self.allowWrite = allowWrite
        self.directory =
            directory
            ?? URL.cachesDirectory.appendingPathComponent(
                "app.orbit.diskexplorer.snapshots", isDirectory: true)
    }

    private func key(_ id: String) -> [UInt8] { Array(SHA256.hash(data: Data(id.utf8))) }
    private func filename(_ id: String) -> String {
        key(id).map { String(format: "%02x", $0) }.joined() + ".orbit"
    }

    private func openDirectory(write: Bool) throws -> Int32 {
        if write && mkdir(directory.path, 0o700) != 0 && errno != EEXIST { throw systemError() }
        let fd = open(directory.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw systemError() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & 0o077 == 0 else {
            close(fd)
            throw POSIXError(.EACCES)
        }
        return fd
    }

    public func load(id: String) -> Snapshot? {
        guard let dir = try? openDirectory(write: false) else { return nil }
        defer { close(dir) }
        let fd = openat(dir, filename(id), O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFREG,
            info.st_mode & 0o077 == 0, info.st_nlink == 1,
            info.st_size > 64, info.st_size <= Self.maxFile
        else { return nil }

        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
        guard let data = try? file.read(upToCount: Int(info.st_size)), data.count == info.st_size else {
            return nil
        }
        let payload = data.dropLast(32)
        guard SHA256.hash(data: payload).elementsEqual(data.suffix(32)),
            payload.starts(with: Self.magic + key(id))
        else { return nil }
        return try? payload.withUnsafeBytes { raw in
            var reader = SnapshotReader(data: raw, index: Self.magic.count + 32)
            return try reader.decode()
        }
    }

    public func save(_ snapshot: Snapshot, id: String) throws {
        var bytes = Self.magic + key(id)
        bytes.reserveCapacity(64 * 1024)
        bytes.number(snapshot.date.timeIntervalSinceReferenceDate.bitPattern)
        bytes.number(snapshot.fullScan.timeIntervalSinceReferenceDate.bitPattern)
        bytes.text(snapshot.cursor?.uuid ?? "")
        if let cursor = snapshot.cursor { bytes.number(cursor.id) }
        var remaining = Self.maxNodes
        try bytes.encode(snapshot.tree, depth: 0, limit: Self.maxFile, remaining: &remaining)
        guard bytes.count <= Self.maxFile - 32 else { throw POSIXError(.EFBIG) }
        bytes.append(contentsOf: SHA256.hash(data: bytes))

        let dir = try openDirectory(write: true)
        defer { close(dir) }
        // Serialize replacements, pruning and Clear across separate Orbit windows.
        guard flock(dir, LOCK_EX) == 0 else { throw systemError() }
        // Settings may have changed during a long scan. Check inside the
        // directory lock so clearing the cache wins over any earlier scan.
        guard allowWrite() else { throw CancellationError() }
        let temp = UUID().uuidString + ".orbit.tmp"
        let name = filename(id)
        let fd = openat(dir, temp, O_WRONLY | O_CLOEXEC | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw systemError() }
        defer {
            close(fd)
            unlinkat(dir, temp, 0)
        }
        try bytes.withUnsafeBytes { raw in
            var written = 0
            while written < raw.count {
                let n = Darwin.write(fd, raw.baseAddress! + written, raw.count - written)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw systemError() }
                written += n
            }
        }
        guard renameat(dir, temp, dir, name) == 0 else { throw systemError() }
        try prune(dir, keeping: name)
    }

    public func clear() throws {
        do {
            let dir = try openDirectory(write: false)
            defer { close(dir) }
            guard flock(dir, LOCK_EX) == 0 else { throw systemError() }
            try prune(dir, keeping: nil)
        } catch let error as POSIXError where error.code == .ENOENT { return }
    }

    // Only remove files owned by this format. Ignore other contents of the directory.
    private func prune(_ dir: Int32, keeping: String?) throws {
        var files = [(name: String, size: Int, time: Int)]()
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path) {
            // An interrupted writer can leave a temporary file. The directory
            // lock guarantees it cannot belong to an in-progress save.
            if name.hasSuffix(".orbit.tmp"), UUID(uuidString: String(name.dropLast(10))) != nil {
                if unlinkat(dir, name, 0) != 0 && errno != ENOENT { throw systemError() }
                continue
            }
            guard name.hasSuffix(".orbit"), name.utf8.count == 70,
                name.prefix(64).allSatisfy(\.isHexDigit)
            else { continue }
            var info = stat()
            guard fstatat(dir, name, &info, AT_SYMLINK_NOFOLLOW) == 0,
                info.st_mode & S_IFMT == S_IFREG
            else { continue }
            files.append((name, Int(info.st_size), info.st_mtimespec.tv_sec))
        }
        var budget = keeping == nil ? 0 : Self.maxTotal
        files.sort {
            if $0.name == keeping || $1.name == keeping { return $0.name != $1.name && $0.name == keeping }
            return $0.time > $1.time
        }
        for file in files {
            if keeping != nil && file.size <= budget {
                budget -= file.size
            } else if unlinkat(dir, file.name, 0) != 0 && errno != ENOENT {
                throw systemError()
            }
        }
    }

    private func systemError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}

// Preorder tree, UTF-8 strings prefixed by byte length, unsigned base-128 integers.
// Small leaf records have no directory fields. Count and byte totals include omitted entries.
extension Array where Element == UInt8 {
    fileprivate mutating func number(_ value: UInt64) {
        var n = value
        while n >= 128 {
            append(UInt8(truncatingIfNeeded: n) | 0x80)
            n >>= 7
        }
        append(UInt8(n))
    }

    fileprivate mutating func text(_ value: String) {
        number(UInt64(value.utf8.count))
        append(contentsOf: value.utf8)
    }

    fileprivate mutating func encode(_ node: DiskNode, depth: Int, limit: Int, remaining: inout Int) throws {
        guard depth <= 130, remaining > 0, count < limit, node.bytes >= 0, node.count >= 0,
            node.skipped >= 0, node.summarized >= 0
        else { throw POSIXError(.EFBIG) }
        remaining -= 1
        append((node.isDirectory ? 1 : 0) | (node.containsHardLinks ? 2 : 0))
        text(node.name)
        number(UInt64(node.bytes))
        number(node.inode)
        guard node.isDirectory else {
            guard (node.logicalBytes ?? 0) >= 0 else { throw POSIXError(.EINVAL) }
            number(UInt64(node.logicalBytes ?? 0))
            return
        }
        number(UInt64(node.count))
        number(UInt64(node.skipped))
        number(UInt64(node.summarized))
        number(UInt64(node.cloudFolders.count))
        for path in node.cloudFolders { text(path) }
        number(UInt64(node.children.count))
        for child in node.children {
            try encode(child, depth: depth + 1, limit: limit, remaining: &remaining)
        }
    }
}

private struct SnapshotReader {
    let data: UnsafeRawBufferPointer
    var index: Int
    var remainingNodes = SnapshotStore.maxNodes
    private enum Invalid: Error { case snapshot }

    mutating func decode() throws -> Snapshot {
        let date = Double(bitPattern: try number())
        let full = Double(bitPattern: try number())
        guard date.isFinite, full.isFinite, abs(date) < 1e12, abs(full) < 1e12 else { throw Invalid.snapshot }
        let uuid = try text(max: 256)
        let cursor = uuid.isEmpty ? nil : ChangeCursor(uuid: uuid, id: try number())
        let tree = try node(depth: 0)
        guard tree.isDirectory, index == data.count else { throw Invalid.snapshot }
        return Snapshot(
            tree: tree, date: Date(timeIntervalSinceReferenceDate: date),
            fullScan: Date(timeIntervalSinceReferenceDate: full), cursor: cursor)
    }

    private mutating func byte() throws -> UInt8 {
        guard index < data.count else { throw Invalid.snapshot }
        defer { index += 1 }
        return data[index]
    }

    private mutating func number() throws -> UInt64 {
        var n: UInt64 = 0
        for shift in stride(from: 0, through: 63, by: 7) {
            let next = try byte()
            guard shift < 63 || next <= 1 else { throw Invalid.snapshot }
            n |= UInt64(next & 127) << shift
            if next < 128 { return n }
        }
        throw Invalid.snapshot
    }

    private mutating func count(max: Int = Int(UInt32.max)) throws -> Int {
        let value = try number()
        guard let n = Int(exactly: value), n <= max else { throw Invalid.snapshot }
        return n
    }

    private mutating func text(max: Int) throws -> String {
        let length = try count(max: max)
        guard length <= data.count - index else { throw Invalid.snapshot }
        let end = index + length
        guard let s = String(validating: data[index..<end], as: UTF8.self), !s.utf8.contains(0) else {
            throw Invalid.snapshot
        }
        index = end
        return s
    }

    private mutating func node(depth: Int) throws -> DiskNode {
        guard depth <= 130, remainingNodes > 0 else { throw Invalid.snapshot }
        remainingNodes -= 1
        let flags = try byte()
        let name = try text(max: 1024)
        guard flags <= 3, !name.isEmpty, name != ".", name != "..", !name.utf8.contains(47),
            let bytes = Int64(exactly: try number())
        else { throw Invalid.snapshot }
        let inode = try number()
        let directory = flags & 1 != 0
        let length = directory ? 0 : try number()
        guard let logical = Int64(exactly: length), logical == 0 || logical > bytes else {
            throw Invalid.snapshot
        }
        let total = directory ? try count() : 0
        let skips = directory ? try count() : 0
        let summarized = directory ? try count() : 0
        var clouds = [String]()
        if directory {
            for _ in 0..<(try count(max: 4096)) {
                let path = try text(max: 4096)
                let parts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
                guard path.hasPrefix("/"), parts.count >= 3, parts.dropLast().last == "Library",
                    parts.last == "CloudStorage" || parts.last == "Mobile Documents",
                    !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." })
                else {
                    throw Invalid.snapshot
                }
                clouds.append(path)
            }
        }
        var children = [DiskNode]()
        if directory {
            let childCount = try count(max: min(remainingNodes, (data.count - index) / 5))
            children.reserveCapacity(childCount)
            var previous = Int64.max
            var left = bytes
            for _ in 0..<childCount {
                let child = try node(depth: depth + 1)
                guard child.bytes <= previous, child.bytes <= left else { throw Invalid.snapshot }
                previous = child.bytes
                left -= child.bytes
                children.append(child)
            }
        }
        return DiskNode(
            name: name, bytes: bytes, isDirectory: directory, children: children,
            count: total, skipped: skips, summarized: summarized, cloudFolders: clouds,
            containsHardLinks: flags & 2 != 0, inode: inode, logicalBytes: logical == 0 ? nil : logical)
    }
}
