import Testing

@testable import DiskCore

struct InsightTests {
    private func folder(_ name: String, _ children: DiskNode...) -> DiskNode {
        DiskNode(
            name: name, bytes: children.reduce(0) { $0 + $1.bytes }, isDirectory: true,
            children: children.sorted { $0.bytes > $1.bytes })
    }
    private var root: DiskNode {
        let file = DiskNode(name: "model.bin", bytes: 30, isDirectory: false)
        let log = DiskNode(name: "session.log", bytes: 20, isDirectory: false)
        return folder(
            "root", folder(".codex", folder("node_modules", file), log),
            DiskNode(name: "image", bytes: 40, isDirectory: false), folder(".git", log))
    }
    @Test func rankedFiles() {
        #expect(
            Lens.files.search(in: root, query: "", limit: 2).map(\.relativePath) == [
                "image", ".codex/node_modules/model.bin",
            ])
        #expect(Lens.files.search(in: root, query: "LOG").count == 2)
        #expect(Lens.files.search(in: root, query: "", cancelled: { true }).isEmpty)
    }
    @Test func nestedToolsCountOnce() {
        #expect(Lens.tools.search(in: root, query: "").map(\.relativePath) == [".codex", ".git"])
        #expect(Lens.tools.search(in: root, query: "modules").first?.node.bytes == 30)
        #expect(
            Lens.contents.search(in: root, query: "MODEL").first?.relativePath
                == ".codex/node_modules/model.bin")
    }
}
