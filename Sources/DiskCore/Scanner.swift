import Darwin
import Foundation

/// Counts and allocated bytes include summarized descendants.
public final class DiskNode: Sendable {
    public let name: String
    public let bytes: Int64
    public let isDirectory: Bool
    /// File length, when substantially larger than the allocated bytes.
    public let logicalBytes: Int64?
    fileprivate let keepVisible: Bool
    public let children: [DiskNode]
    public let count: Int
    public let skipped: Int
    public let containsHardLinks: Bool
    public let inode: UInt64
    /// Provider directories left out of this subtree. Scan a path directly to opt in.
    public let cloudFolders: [String]
    /// Number of immediate children omitted. Scan this folder directly to see them all.
    public let summarized: Int

    public init(
        name: String, bytes: Int64, isDirectory: Bool, children: [DiskNode] = [],
        count: Int = 0, skipped: Int = 0, summarized: Int = 0, cloudFolders: [String] = [],
        containsHardLinks: Bool = false, inode: UInt64 = 0, logicalBytes: Int64? = nil
    ) {
        self.name = name
        self.containsHardLinks = containsHardLinks
        self.inode = inode
        self.bytes = bytes
        self.isDirectory = isDirectory
        self.children = children
        self.logicalBytes = logicalBytes
        // A blocked subtree or nearly empty sparse disk can have zero allocated bytes.
        keepVisible =
            skipped > 0 || logicalBytes != nil || (isDirectory && children.contains { $0.keepVisible })
        self.count = count
        self.skipped = skipped
        self.cloudFolders = cloudFolders
        self.summarized = summarized
    }
}

/// Call scan on a worker thread. Cancellation is permanent for this scanner.
public final class DiskScanner: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    fileprivate let home: URL
    fileprivate let userRoots: Set<String>
    fileprivate let includeCloud: Bool
    fileprivate let detailLimit: Int
    fileprivate let descriptorLimit: Int?

    public convenience init(includeCloud: Bool = false) {
        self.init(detailLimit: 100_000, includeCloud: includeCloud)
    }

    init(
        detailLimit: Int, descriptorLimit: Int? = nil, includeCloud: Bool = false,
        userRoots: Set<String> = ["/Users", "/System/Volumes/Data/Users"], home: URL = .homeDirectory
    ) {
        self.home = home
        self.userRoots = userRoots
        self.includeCloud = includeCloud
        self.detailLimit = detailLimit
        self.descriptorLimit = descriptorLimit
    }

    public func cancel() {
        lock.withLock { cancelled = true }
    }

    public var isCancelled: Bool { lock.withLock { cancelled } }

    fileprivate func checkCancellation() throws {
        if lock.withLock({ cancelled }) { throw CancellationError() }
    }

    /// Both callbacks run serially on scan workers. Preview sizes are partial
    /// totals keyed by immediate child, including work still in progress.
    public func scan(
        _ url: URL, reusing prior: DiskNode? = nil, changes: [String]? = nil,
        preview: (([String: Int64]) -> Void)? = nil,
        progress: @escaping (Int, Int64, String) -> Void
    ) throws -> DiskNode {
        try checkCancellation()
        guard url.isFileURL else { throw CocoaError(.fileReadUnsupportedScheme) }
        let root = url.path == "/" ? URL(fileURLWithPath: "/System/Volumes/Data") : url
        let fd = open(root.path, Walk.flags)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let directory = Directory(fd)
        var info = stat()
        guard fstat(fd, &info) == 0 else { throw POSIXError(.EIO) }
        let walk = Walk(self, device: info.st_dev, preview: preview, progress: progress)
        let baseline = !includeCloud && prior?.inode == info.st_ino && changes != nil ? prior : nil
        let result = try walk.run(root, directory, info.st_ino, baseline, changes)
        try checkCancellation()
        return result
    }
}

// Only names reported by the current directory read are opened. Events and
// snapshots decide which subtrees to reuse but never supply paths to openat.
private final class Changes {
    var children = [String: Changes]()

    init(_ paths: [String] = []) {
        for path in paths {
            var current = self
            for part in path.split(separator: "/") {
                let key = part.lowercased()
                if current.children[key] == nil { current.children[key] = Changes() }
                current = current.children[key]!
            }
        }
    }
}

private final class Directory {
    let fd: Int32
    init(_ fd: Int32) { self.fd = fd }
    deinit { close(fd) }
}

// One frame per active directory. Only the reading worker mutates it until
// publication. Later merges and child allocation happen under Walk.condition.
private final class Frame {
    let name: String
    let path: String
    let depth: Int
    let branch: String?
    let parent: Frame?
    var inode: ino_t = 0
    var containsHardLinks = false
    var previous = [String: DiskNode]()
    var changes: Changes?

    func prepare(_ node: DiskNode?, _ changes: Changes?) {
        guard let node, node.inode == inode else { return }
        self.changes = changes
        for child in node.children where child.isDirectory { previous[child.name] = child }
    }

    func merge(_ node: DiskNode) {
        children.append(node)
        compactIfNeeded()
        bytes += node.bytes
        count += node.count
        skipped += node.skipped
        if node.containsHardLinks { containsHardLinks = true }
        if !node.cloudFolders.isEmpty { cloudFolders.append(contentsOf: node.cloudFolders) }
    }

    var pending: [String] = []
    var remaining = 0
    var children: [DiskNode] = []
    var bytes: Int64 = 0
    var count = 0
    var skipped = 0
    var cloudFolders = [String]()
    var summarized = 0
    var compactAt = 4096

    init(name: String, path: String, parent: Frame?) {
        self.name = name
        self.path = path
        self.parent = parent
        depth = (parent?.depth ?? -1) + 1
        branch = parent == nil ? nil : parent?.branch ?? name
    }

    func compactIfNeeded() {
        if depth > 0 && children.count >= compactAt {
            sortAndTrim()
            compactAt = max(4096, children.count * 2)
        }
    }

    func finish(largeScan: Bool) -> DiskNode {
        if depth > 3 && largeScan && bytes < 1_000_000 {
            let total = children.count
            children = children.filter(\.keepVisible)
            summarized += total - children.count
            sortAndTrim()
        } else {
            sortAndTrim()
        }
        return DiskNode(
            name: name, bytes: bytes, isDirectory: true, children: children,
            count: count, skipped: skipped, summarized: summarized, cloudFolders: cloudFolders.sorted(),
            containsHardLinks: containsHardLinks, inode: inode)
    }

    private func sortAndTrim() {
        children.sort { $0.bytes == $1.bytes ? $0.name < $1.name : $0.bytes > $1.bytes }
        guard depth > 0, children.count > 16 else { return }
        let keep = max(16, children.firstIndex { $0.bytes < 1_000_000 } ?? children.count)
        guard keep < children.count else { return }
        let retained = children.dropFirst(keep).filter(\.keepVisible)
        summarized += children.count - keep - retained.count
        children = Array(children.prefix(keep)) + retained
    }
}

private final class Walk: @unchecked Sendable {
    static let flags = O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC
    private let scanner: DiskScanner
    private let device: dev_t
    private let preview: (([String: Int64]) -> Void)?
    private let progress: (Int, Int64, String) -> Void
    private let condition = NSCondition()
    // Bound descriptors even if workers descend many deep trees at once.
    // Beyond this budget only retain ancestry, not an open file per level.
    private let descriptorBudget: Int = {
        var limit = rlimit()
        guard getrlimit(RLIMIT_NOFILE, &limit) == 0 else { return 32 }
        return Int(min(128, limit.rlim_cur / 2))
    }()
    private var stack: [(Frame, Directory?)] = []
    private var result: DiskNode?
    private var failure: Error?
    private let linksLock = NSLock()
    private var hardLinks = Set<UInt64>()
    private var items = 0
    private var bytes: Int64 = 0
    private var totals = [String: Int64]()
    private var nextUpdate: UInt64 = 0
    private var nextPreview: UInt64 = 0
    private let capacity = 64 * 1024

    init(
        _ scanner: DiskScanner, device: dev_t, preview: (([String: Int64]) -> Void)?,
        progress: @escaping (Int, Int64, String) -> Void
    ) {
        self.scanner = scanner
        self.device = device
        self.preview = preview
        self.progress = progress
    }

    func run(_ url: URL, _ directory: Directory, _ inode: UInt64, _ prior: DiskNode?, _ changes: [String]?)
        throws -> DiskNode
    {
        let root = Frame(name: url.lastPathComponent, path: url.path, parent: nil)
        root.inode = inode
        if let prior, let changes { root.prepare(prior, Changes(changes)) }
        progress(0, 0, url.path)
        try scanner.checkCancellation()
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: capacity, alignment: 8)
        defer { buffer.deallocate() }
        try read(directory, root, buffer)
        if result == nil {
            DispatchQueue.concurrentPerform(iterations: 6) { _ in
                let scratch = UnsafeMutableRawPointer.allocate(byteCount: self.capacity, alignment: 8)
                defer { scratch.deallocate() }
                do {
                    while let (parent, dir, name) = self.next() {
                        try self.scanner.checkCancellation()
                        let frame = Frame(name: name, path: parent.path + "/" + name, parent: parent)
                        let parentDirectory = dir ?? self.reopen(parent, from: directory)
                        let fd =
                            parentDirectory.map { folder in
                                frame.depth <= 128 ? openat(folder.fd, name, Self.flags) : -1
                            } ?? -1
                        guard fd >= 0 else {
                            frame.skipped = 1
                            if parentDirectory != nil, errno == EACCES || errno == EPERM {
                                self.recordKnownStorage(in: frame)
                            }
                            self.complete(frame)
                            continue
                        }
                        let child = Directory(fd)
                        var info = stat()
                        guard fstat(fd, &info) == 0, info.st_dev == self.device else {
                            frame.skipped = 1
                            self.complete(frame)
                            continue
                        }
                        frame.inode = info.st_ino
                        if let previous = parent.previous[name] {
                            frame.prepare(previous, parent.changes?.children[name.lowercased()])
                        }
                        try self.read(child, frame, scratch)
                    }
                } catch {
                    self.condition.withLock {
                        self.failure = self.failure ?? error
                        self.condition.broadcast()
                    }
                }
            }
        }
        if let failure { throw failure }
        guard let result else { throw POSIXError(.EIO) }
        preview?(totals)
        progress(result.count, result.bytes, url.path)
        return result
    }

    // Reopen one component at a time relative to the original root. This
    // preserves O_NOFOLLOW and detects replacements or new nested mounts.
    private func reopen(_ frame: Frame, from root: Directory) -> Directory? {
        var ancestors = [Frame]()
        var cursor = frame
        while let parent = cursor.parent {
            ancestors.append(cursor)
            cursor = parent
        }
        var current = root
        for ancestor in ancestors.reversed() {
            let fd = openat(current.fd, ancestor.name, Self.flags)
            guard fd >= 0 else { return nil }
            current = Directory(fd)
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_dev == device,
                info.st_ino == ancestor.inode
            else { return nil }
        }
        return current
    }

    // Prefer the most recently discovered subtree, even if the root only
    // contains one folder. Siblings share a parent descriptor until opened.
    private func next() -> (Frame, Directory?, String)? {
        condition.lock()
        defer { condition.unlock() }
        while stack.isEmpty && result == nil && failure == nil { condition.wait() }
        guard failure == nil, let (parent, dir) = stack.last, let name = parent.pending.popLast() else {
            return nil
        }
        if parent.pending.isEmpty { stack.removeLast() }
        return (parent, dir, name)
    }

    private func complete(_ frame: Frame) {
        var current = frame
        while true {
            let large = condition.withLock { items > scanner.detailLimit }
            let node = current.finish(largeScan: large)
            condition.lock()
            guard let parent = current.parent else {
                result = node
                condition.broadcast()
                condition.unlock()
                return
            }
            parent.merge(node)
            parent.remaining -= 1
            let done = parent.remaining == 0
            condition.unlock()
            if !done { return }
            current = parent
        }
    }

    // Directory listing and reading an individual file's allocation have
    // separate permissions. Keep the skip, and only count a known local,
    // single-link regular file if its own metadata is available.
    private func recordKnownStorage(in frame: Frame) {
        guard
            frame.name == GuestStorage.containerName
                || (frame.name == "data" && frame.parent?.name == GuestStorage.containerName),
            frame.count == 0, frame.depth < 127
        else { return }
        let isContainer = frame.name == GuestStorage.containerName
        let folder = URL(fileURLWithPath: frame.path, isDirectory: true)
        let data = isContainer ? folder.appendingPathComponent("data", isDirectory: true) : folder
        guard GuestStorage.isContainer(data.deletingLastPathComponent(), home: scanner.home),
            let image = try? GuestStorage.measure(in: data, device: device)
        else { return }
        let child =
            isContainer
            ? DiskNode(
                name: "data", bytes: image.bytes, isDirectory: true, children: [image], count: 1, skipped: 1)
            : image
        frame.children = [child]
        frame.count = child.count + 1
        frame.bytes = child.bytes
        condition.withLock {
            items += frame.count
            bytes += frame.bytes
            if let branch = frame.branch, preview != nil { totals[branch, default: 0] += frame.bytes }
        }
    }

    private func read(_ directory: Directory, _ frame: Frame, _ buffer: UnsafeMutableRawPointer) throws {
        var attributes = Entry.attributes
        while true {
            try scanner.checkCancellation()
            let n = getattrlistbulk(
                directory.fd, &attributes, buffer, capacity, UInt64(FSOPT_PACK_INVAL_ATTRS))
            if n == 0 { break }
            if n < 0 {
                if errno == EINTR { continue }
                if frame.depth == 0 { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                frame.skipped += 1
                if errno == EACCES || errno == EPERM { recordKnownStorage(in: frame) }
                break
            }
            let start = frame.count
            let initial = frame.bytes
            var offset = 0
            for _ in 0..<n {
                guard offset + 4 <= capacity else { throw POSIXError(.EIO) }
                let raw = UnsafeRawPointer(buffer + offset)
                let length = Int(raw.loadUnaligned(as: UInt32.self))
                guard length >= 4, offset + length <= capacity else { throw POSIXError(.EIO) }
                offset += length
                guard let entry = Entry(raw, length: length) else {
                    frame.skipped += 1
                    continue
                }
                if entry.kind == VDIR.rawValue {
                    if entry.mount { continue }
                    // A provider can block even a metadata-only read. Decide before
                    // opening the directory, and only at a real user Library boundary.
                    if !scanner.includeCloud, frame.name == "Library",
                        entry.name == "CloudStorage" || entry.name == "Mobile Documents"
                    {
                        let users = URL(fileURLWithPath: frame.path, isDirectory: true)
                            .deletingLastPathComponent().deletingLastPathComponent().path
                        if scanner.userRoots.contains(users) {
                            frame.cloudFolders.append(frame.path + "/" + entry.name)
                            continue
                        }
                    }
                    frame.count += 1
                    // Re-enumerate every changed ancestor (including its direct files).
                    // Always revisit multi-link paths together so a shared inode is
                    // charged exactly once even after a link is moved or removed.
                    if let old = frame.previous[entry.name], entry.id != 0,
                        old.inode == entry.id, !old.containsHardLinks, old.skipped == 0,
                        frame.changes?.children[entry.name.lowercased()] == nil
                    {
                        frame.merge(old)
                        if frame.depth == 0 && preview != nil { totals[entry.name] = old.bytes }
                        continue
                    }
                    frame.pending.append(entry.name)
                    if frame.depth == 0 && preview != nil { totals[entry.name] = 0 }
                } else if entry.kind == VREG.rawValue {
                    frame.count += 1
                    if entry.links > 1 { frame.containsHardLinks = true }
                    let duplicate =
                        entry.links > 1 && linksLock.withLock { !hardLinks.insert(entry.id).inserted }
                    let size = duplicate ? 0 : entry.size
                    frame.bytes += size
                    frame.children.append(
                        DiskNode(
                            name: entry.name, bytes: size, isDirectory: false,
                            logicalBytes: duplicate ? nil : entry.logicalBytes))
                    if frame.depth == 0 && preview != nil { totals[entry.name] = size }
                }
            }
            frame.compactIfNeeded()
            condition.lock()
            items += frame.count - start
            bytes += frame.bytes - initial
            if let branch = frame.branch, preview != nil {
                totals[branch, default: 0] += frame.bytes - initial
            }
            let now = DispatchTime.now().uptimeNanoseconds
            if now >= nextUpdate {
                nextUpdate = now + 120_000_000
                progress(items, bytes, frame.path)
                if now >= nextPreview {
                    nextPreview = now + 450_000_000
                    preview?(totals)
                }
            }
            condition.unlock()
        }
        if frame.pending.isEmpty {
            complete(frame)
        } else {
            frame.remaining = frame.pending.count
            condition.withLock {
                stack.append(
                    (frame, stack.count < (scanner.descriptorLimit ?? descriptorBudget) ? directory : nil))
                condition.broadcast()
            }
        }
    }
}

// Darwin uses 4-byte field alignment. FSOPT_PACK_INVAL_ATTRS fixes the
// offsets even if an attribute isn't supported. The file and directory
// tails share offset 52. See getattrlistbulk(2), getattrlist(2).
private struct Entry {
    static let attributes: attrlist = {
        var request = attrlist()
        request.bitmapcount = UInt16(ATTR_BIT_MAP_COUNT)
        request.commonattr =
            UInt32(ATTR_CMN_RETURNED_ATTRS)
            | UInt32(
                ATTR_CMN_ERROR | ATTR_CMN_NAME | ATTR_CMN_OBJTYPE | ATTR_CMN_FLAGS | ATTR_CMN_FILEID)
        request.dirattr = UInt32(ATTR_DIR_MOUNTSTATUS)
        request.fileattr = UInt32(ATTR_FILE_LINKCOUNT | ATTR_FILE_TOTALSIZE | ATTR_FILE_ALLOCSIZE)
        return request
    }()

    let name: String
    let kind: UInt32
    let mount: Bool
    let links: UInt32
    let id: UInt64
    let size: Int64
    let logicalBytes: Int64?

    init?(_ raw: UnsafeRawPointer, length: Int) {
        guard length >= 56 else { return nil }
        let valid = raw.loadUnaligned(fromByteOffset: 4, as: attribute_set_t.self)
        let required = UInt32(ATTR_CMN_NAME | ATTR_CMN_OBJTYPE)
        guard valid.commonattr & required == required,
            raw.loadUnaligned(fromByteOffset: 24, as: UInt32.self) == 0
        else { return nil }
        let ref = raw.loadUnaligned(fromByteOffset: 28, as: attrreference_t.self)
        let start = 28 + Int(ref.attr_dataoffset)
        guard start >= 56, ref.attr_length > 1, start + Int(ref.attr_length) <= length else { return nil }
        let utf8 = UnsafeRawBufferPointer(start: raw + start, count: Int(ref.attr_length) - 1)
        guard let name = String(validating: utf8, as: UTF8.self),
            name != ".", name != "..", !utf8.contains(47), !utf8.contains(0)
        else { return nil }
        self.name = name
        kind = raw.loadUnaligned(fromByteOffset: 36, as: UInt32.self)
        let flags = raw.loadUnaligned(fromByteOffset: 40, as: UInt32.self)
        id = raw.loadUnaligned(fromByteOffset: 44, as: UInt64.self)
        let tail = raw.loadUnaligned(fromByteOffset: 52, as: UInt32.self)
        mount = flags & UInt32(SF_FIRMLINK) != 0 || tail & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0
        links = tail
        if kind == VREG.rawValue {
            guard length >= 72, start >= 72, valid.fileattr & UInt32(ATTR_FILE_ALLOCSIZE) != 0,
                links <= 1 || valid.commonattr & UInt32(ATTR_CMN_FILEID) != 0
            else { return nil }
            let length = raw.loadUnaligned(fromByteOffset: 56, as: Int64.self)
            size = max(0, raw.loadUnaligned(fromByteOffset: 64, as: Int64.self))
            logicalBytes =
                valid.fileattr & UInt32(ATTR_FILE_TOTALSIZE) != 0 && length > size
                    && length - size >= 1_000_000 ? length : nil
        } else {
            logicalBytes = nil
            size = 0
        }
    }
}
