import Foundation
import Testing

@testable import DiskCore

struct JournalTests {
    @Test func invalidOrCancelledRequestsRequireFullScan() {
        let root = URL(fileURLWithPath: "/System/Volumes/Data")
        let cursor = ChangeCursor(uuid: "invalid", id: 1)
        #expect(Journal.changedDirectories(under: root, since: cursor, cancelled: { false }) == nil)
        #expect(Journal.changedDirectories(under: root, since: cursor, cancelled: { true }) == nil)
        #expect(Journal.cursor(for: root.appendingPathComponent(UUID().uuidString)) == nil)
    }

    @Test(
        .enabled(
            if: Journal.cursor(for: URL(fileURLWithPath: "/private/tmp")) != nil,
            "Requires access to the FSEvents daemon"))
    func deviceHistoryFindsSyntheticChangesUnderBothDataPaths() throws {
        let disk = URL(fileURLWithPath: "/System/Volumes/Data")
        let relative = "private/tmp/Orbit-\(UUID().uuidString)"
        let root = URL(fileURLWithPath: "/" + relative)
        let child = root.appendingPathComponent("child")
        try FileManager.default.createDirectory(at: child, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let cursor = try #require(Journal.cursor(for: root))
        let diskCursor = try #require(Journal.cursor(for: disk))
        #expect(cursor.uuid == diskCursor.uuid)
        let file = child.appendingPathComponent("payload")
        try Data([1]).write(to: file)

        // Events are asynchronous. Only inspect the synthetic path and never
        // print the rest of the device history, even on assertion failure.
        for scope in [root, disk.appendingPathComponent(relative), disk] {
            let expected = scope == disk ? relative + "/child" : "child"
            var found = false
            for _ in 0..<10 {
                let changes = Journal.changedDirectories(under: scope, since: cursor, cancelled: { false })
                found = changes?.contains(expected) == true
                if found { break }
                Thread.sleep(forTimeInterval: 0.1)
            }
            #expect(found)
        }
    }
}
