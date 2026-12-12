import Foundation

public struct Match {
    public let chain: [DiskNode]
    public var node: DiskNode { chain.last! }
    public var relativePath: String { chain.map(\.name).joined(separator: "/") }

    public let diskLabel: String?
    public let unmeasured: Bool

    public init(chain: [DiskNode], diskLabel: String? = nil, unmeasured: Bool = false) {
        self.diskLabel = diskLabel
        precondition(!chain.isEmpty)
        self.unmeasured = unmeasured || (chain.last!.skipped > 0 && chain.last!.bytes == 0)
        self.chain = chain
    }
}

public enum Lens: String, CaseIterable {
    case contents = "Contents"
    case files = "Large files"
    case virtual = "Virtual disks"
    case tools = "AI & dev"
    case changes = "Changes"

    private static let knownNames: Set<String> = [
        ".codex", ".claude", ".cursor", ".cursor-server", ".aider", ".continue",
        ".ollama", "huggingface", "lm studio", ".lmstudio", "com.openai.chat",
        "claude", "cursor", "github.copilot", ".windsurf", ".gemini", ".opencode",
        ".cache", ".npm", ".pnpm-store", "pnpm", "node_modules", ".gradle",
        ".m2", ".cargo", ".rustup", ".venv", "venv", ".tox", ".git", ".build",
        "deriveddata", "coresimulator", "archives", "swiftpm", "homebrew", "pip",
        ".docker", "yarn", "target",
        ".next", ".turbo", "__pycache__", "uv", "go-build", "worktrees",
    ]

    // Most views can prune subtrees smaller than the last ranked hit. Virtual
    // disks also needs to find providers whose storage is completely unreadable.
    public func search(
        in root: DiskNode, query: String, limit: Int = 250,
        ancestors: [String] = [], cancelled: () -> Bool = { false }
    ) -> [Match] {
        guard limit > 0 else { return [] }
        var found = [Match]()
        var chain = [DiskNode]()
        var blocked = [Match]()
        func add(_ label: String?, unknown: Bool = false) {
            let item = Match(chain: chain, diskLabel: label, unmeasured: unknown)
            if unknown && self == .virtual {
                if blocked.count < limit { blocked.append(item) }
                return
            }
            let index = found.firstIndex { $0.node.bytes < item.node.bytes } ?? found.endIndex
            found.insert(item, at: index)
            if found.count > limit { found.removeLast() }
        }
        @discardableResult
        func visit(_ parent: DiskNode, provider: DiskProvider?) -> Bool {
            var hasDisk = false
            for child in parent.children {
                if cancelled() { break }
                if self != .virtual && found.count == limit && child.bytes <= found.last!.node.bytes { break }
                let name = child.name.lowercased()
                let container = child.isDirectory ? DiskProvider.container(name) : nil
                let label = self == .tools ? nil : DiskProvider.label(child, name: name, provider: provider)
                let matches: Bool
                switch self {
                case .contents: matches = true
                case .changes: return false
                case .files: matches = !child.isDirectory
                case .tools:
                    matches = child.isDirectory && (container != nil || Self.knownNames.contains(name))
                case .virtual: matches = label != nil
                }
                let byName = query.isEmpty || child.name.localizedCaseInsensitiveContains(query)
                let byLabel = !byName && label?.localizedCaseInsensitiveContains(query) == true
                chain.append(child)
                if matches && (byName || byLabel) {
                    let unknown = child.skipped > 0 && child.bytes == 0
                    add(label ?? (unknown ? container?.rawValue : nil), unknown: unknown)
                    hasDisk = hasDisk || label != nil
                } else if child.isDirectory {
                    let nested = visit(child, provider: container ?? (name == "orbstack" ? .orb : provider))
                    if self == .virtual, !nested, let container, child.skipped > 0,
                        name != ".orbstack",
                        byName || container.rawValue.localizedCaseInsensitiveContains(query)
                    {
                        add(container.rawValue, unknown: true)
                    }
                    hasDisk = hasDisk || nested
                }
                chain.removeLast()
            }
            return hasDisk
        }
        let provider = (ancestors + [root.name]).reversed().compactMap {
            $0.lowercased() == "orbstack" ? .orb : DiskProvider.container($0.lowercased())
        }.first
        visit(root, provider: provider)
        if blocked.isEmpty { return found }
        return Array((blocked + found).prefix(limit))
    }
}
