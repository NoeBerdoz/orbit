import DiskCore
import SwiftUI

/// An in-memory, opt-in scan of one mounted Docker volume.
struct VolumeContents: View {
    let url: URL
    let demo: Bool
    @StateObject private var scan = VolumeScan()
    @State private var path = [DiskNode]()
    @State private var hovered: String?

    private var folderURL: URL {
        path.reduce(url) { $0.appendingPathComponent($1.name, isDirectory: true) }
    }

    var body: some View {
        VStack(spacing: 10) {
            if let folder = path.last ?? scan.root {
                HStack {
                    if !path.isEmpty {
                        Button {
                            path.removeLast()
                        } label: {
                            Label("Up", systemImage: "chevron.left")
                        }
                    }
                    Text(path.isEmpty ? "Volume contents" : path.map(\.name).joined(separator: " / "))
                        .font(.headline).lineLimit(1).truncationMode(.head)
                    Spacer()
                    Text(amount(folder)).monospacedDigit().foregroundStyle(Color.ice)
                    if !demo {
                        Button("Show in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([folderURL])
                        }
                    }
                }
                if folder.children.isEmpty {
                    Text(emptyMessage(folder)).foregroundStyle(Color.quiet)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 3) {
                            ForEach(folder.children, id: \.name) { child in
                                row(child, largest: max(folder.children.first?.bytes ?? 0, 1))
                            }
                        }
                    }.id(ObjectIdentifier(folder))
                    HStack {
                        Text("Largest first")
                        if folder.summarized > 0 {
                            Text("· \(folder.summarized.formatted()) smaller items grouped")
                        }
                        if folder.skipped > 0 { Text("· \(folder.skipped.formatted()) skipped") }
                        Spacer()
                    }.font(.caption).foregroundStyle(Color.quiet)
                }
            } else {
                Spacer()
                if scan.running { ProgressView().controlSize(.small) }
                Text(scan.message).foregroundStyle(Color.quiet)
                if scan.running {
                    Button("Cancel scan") { scan.stop() }
                } else {
                    Button("Scan again") { scan.start(url, demo: demo) }
                }
                Spacer()
            }
        }
        .onAppear { scan.start(url, demo: demo) }
        .onDisappear { scan.stop() }
    }

    private func amount(_ item: DiskNode) -> String {
        if item.skipped > 0 && item.bytes == 0 { return "Unknown" }
        return (item.skipped > 0 ? "≥ " : "") + sizeText(item.bytes)
    }

    private func emptyMessage(_ item: DiskNode) -> String {
        if item.skipped > 0 { return "Some items couldn’t be read. Check access in OrbStack." }
        if item.summarized > 0 { return "This folder contains \(item.summarized.formatted()) grouped items." }
        return "No files or folders found here."
    }

    private func row(_ item: DiskNode, largest: Int64) -> some View {
        Button {
            hovered = nil
            if item.isDirectory {
                path.append(item)
            } else if !demo {
                NSWorkspace.shared.activateFileViewerSelecting([
                    folderURL.appendingPathComponent(item.name, isDirectory: false)
                ])
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: item.isDirectory ? "folder.fill" : "doc.fill")
                    .foregroundStyle(Color.ice).frame(width: 20)
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    GeometryReader { box in
                        Capsule().fill(.white.opacity(0.1))
                        Capsule().fill(Color.ice)
                            .frame(width: box.size.width * Double(item.bytes) / Double(largest))
                    }.frame(height: 4)
                }
                Text(amount(item)).monospacedDigit().frame(width: 112, alignment: .trailing)
                Image(systemName: item.isDirectory ? "chevron.right" : "arrow.up.forward.square")
                    .foregroundStyle(Color.quiet).frame(width: 18).opacity(demo && !item.isDirectory ? 0 : 1)
            }
            .padding(10).background(
                .white.opacity(hovered == item.name ? 0.13 : 0.045),
                in: RoundedRectangle(cornerRadius: 11)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(!demo || item.isDirectory)
        .onHover { inside in
            if inside { hovered = item.name } else if hovered == item.name { hovered = nil }
        }
        .help(
            item.isDirectory ? "Explore \(item.name)" : demo ? "Sample file" : "Show \(item.name) in Finder")
    }
}

@MainActor private final class VolumeScan: ObservableObject {
    @Published var root: DiskNode?
    @Published var message = ""
    @Published private var worker: DiskScanner?
    var running: Bool { worker != nil }

    func stop() {
        worker?.cancel()
        worker = nil
        message = "Scan stopped."
    }

    func start(_ url: URL, demo: Bool) {
        guard !running, root == nil else { return }
        if demo {
            #if DEBUG
                let divisor: Int64 = url.lastPathComponent == "preview_cache" ? 10 : 1
                let data = DiskNode(name: "records.bin", bytes: 16_000_000_000 / divisor, isDirectory: false)
                let logs = DiskNode(name: "archive.log", bytes: 2_000_000_000 / divisor, isDirectory: false)
                let folders = [("Database", data), ("Logs", logs)].map { name, file in
                    DiskNode(name: name, bytes: file.bytes, isDirectory: true, children: [file], count: 1)
                }
                root = DiskNode(
                    name: "Sample", bytes: data.bytes + logs.bytes,
                    isDirectory: true, children: folders, count: 4)
            #endif
            return
        }
        let reader = DiskScanner(includeCloud: false)
        worker = reader
        message = "Connecting to the mounted volume…"
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard OrbReader.isMountedVolume(url) else {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.worker === reader else { return }
                    self.worker = nil
                    self.message = "Volume unavailable. Go back and refresh OrbStack."
                }
                return
            }
            let result = try? reader.scan(url) { [weak self] items, bytes, _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.worker === reader else { return }
                    self.message = "Scanning volume · \(items.formatted()) items · \(sizeText(bytes))"
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.worker === reader else { return }
                self.worker = nil
                self.root = result
                if result == nil {
                    self.message = "Couldn’t read this volume. Check that it’s still mounted in OrbStack."
                }
            }
        }
    }
}
