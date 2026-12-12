import Foundation

/// Compare one level at a time. Grouped-out entries have no known individual
/// prior size, so do not report them as new or deleted.
public struct SizeChange: Identifiable, Sendable {
    public let id: String
    public let previous: DiskNode?
    public let current: DiskNode?
    public var delta: Int64 { (current?.bytes ?? 0) - (previous?.bytes ?? 0) }

    public static func compare(_ before: DiskNode, _ after: DiskNode, query: String = "") -> [SizeChange] {
        var prior = [String: DiskNode]()
        for child in before.children { prior[child.name] = child }
        var output = [SizeChange]()
        func matches(_ name: String) -> Bool {
            query.isEmpty || name.localizedCaseInsensitiveContains(query)
        }
        for child in after.children {
            let old = prior.removeValue(forKey: child.name)
            guard old?.bytes != child.bytes, matches(child.name) else { continue }
            if old == nil && before.summarized > 0 { continue }
            let change = SizeChange(id: child.name, previous: old, current: child)
            if change.delta != 0 { output.append(change) }
        }
        if after.summarized == 0 {
            for old in prior.values where old.bytes > 0 && matches(old.name) {
                output.append(SizeChange(id: old.name, previous: old, current: nil))
            }
        }
        return output.sorted {
            if abs($0.delta) == abs($1.delta) { return $0.id < $1.id }
            return abs($0.delta) > abs($1.delta)
        }
    }
}
