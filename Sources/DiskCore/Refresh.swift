import Foundation

public struct Refresh: Sendable {
    public let snapshot: Snapshot
    public let previous: Snapshot?
    public let incremental: Bool
    public let seconds: TimeInterval
    public let saveFailed: Bool

    /// Runs on the serial scan queue. The journal marker precedes the read, so
    /// writes racing this scan are seen on the next pass as well.
    public static func run(
        worker: DiskScanner, url: URL, key: String?, memory: Snapshot?,
        store: SnapshotStore?, force: Bool,
        restore: (Snapshot) -> Void, phase: (String) -> Void,
        preview: @escaping ([String: Int64]) -> Void,
        progress: @escaping (Int, Int64, String) -> Void
    ) throws -> Refresh {
        let start = ProcessInfo.processInfo.systemUptime
        let prior = key.flatMap { memory ?? store?.load(id: $0) }
        if let prior { restore(prior) }
        if worker.isCancelled { throw CancellationError() }
        let cursor = key == nil ? nil : Journal.cursor(for: url)
        var changes: [String]?
        if !force, let prior, let old = prior.cursor, let cursor,
            cursor.uuid == old.uuid, cursor.id >= old.id,
            (0..<86400).contains(Date().timeIntervalSince(prior.fullScan))
        {
            changes = Journal.changedDirectories(under: url, since: old, cancelled: { worker.isCancelled })
        }
        if worker.isCancelled { throw CancellationError() }
        phase(changes == nil ? "Full scan" : "Checking changes")
        let tree = try worker.scan(
            url, reusing: prior?.tree, changes: changes, preview: preview, progress: progress)
        let now = Date()
        let incremental = changes != nil && prior?.tree.inode == tree.inode
        let snap = Snapshot(
            tree: tree, date: now, fullScan: incremental ? (prior?.fullScan ?? now) : now, cursor: cursor)
        var saveFailed = false
        if let key, let store, !worker.isCancelled {
            do { try store.save(snap, id: key) } catch { saveFailed = true }
        }
        return Refresh(
            snapshot: snap, previous: prior, incremental: incremental,
            seconds: ProcessInfo.processInfo.systemUptime - start, saveFailed: saveFailed)
    }
}
