import DiskCore
import SwiftUI

struct Changes: View {
    @EnvironmentObject var model: Explorer
    let root: DiskNode

    var body: some View {
        if let snapshot = model.previous, let prior = model.baseline {
            VStack(spacing: 16) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Since " + snapshot.date.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(Color.quiet)
                        Text(summary(root.bytes - prior.bytes))
                            .font(.system(size: 25, weight: .medium))
                    }
                    Spacer()
                    Label("More space used", systemImage: "arrow.up.right").foregroundStyle(Color.gain)
                    Label("Less used", systemImage: "arrow.down.right").foregroundStyle(Color.loss)
                }.padding(.horizontal, 12)
                if model.matches == nil {
                    Spacer()
                    ProgressView()
                    Spacer()
                } else if model.differences.isEmpty {
                    ContentUnavailableView(
                        "No matching size changes", systemImage: "equal.circle",
                        description: Text("Try another folder or refresh after files change."))
                } else {
                    let maximum = abs(model.differences.first?.delta ?? 1)
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(model.differences) { change in
                                ChangeRow(change: change, maximum: maximum)
                            }
                        }.padding(10)
                    }.id(ObjectIdentifier(root))
                        .background(Color(rgb: 0x182e5e).opacity(0.35), in: .rect(cornerRadius: 21))
                        .overlay(RoundedRectangle(cornerRadius: 21).stroke(.white.opacity(0.09)))
                }
            }
        } else if model.previous != nil {
            ContentUnavailableView(
                "No earlier folder to compare", systemImage: "folder.badge.questionmark",
                description: Text("Switch to Contents to explore this folder."))
        } else if model.progress != nil {
            ContentUnavailableView(
                "Checking for changes…", systemImage: "arrow.triangle.2.circlepath",
                description: Text("Keep exploring Contents while Orbit updates the saved scan."))
        } else {
            ContentUnavailableView(
                "First scan ready for comparison", systemImage: "clock.arrow.circlepath",
                description: Text("Rescan this drive after files change to see which folders grew or shrank.")
            )
        }
    }
    func summary(_ delta: Int64) -> String {
        if delta == 0 { return "No net change" }
        return sizeText(abs(delta)) + (delta > 0 ? " more used" : " less used")
    }
}

extension Color {
    fileprivate static let gain = Color(rgb: 0xffaa85)
    fileprivate static let loss = Color(rgb: 0x6ce5d6)
}

private struct ChangeRow: View {
    @EnvironmentObject var model: Explorer
    let change: SizeChange
    let maximum: Int64
    @State private var highlighted = false

    var body: some View {
        let tint: Color = change.delta > 0 ? .gain : .loss
        let folder = (change.current ?? change.previous)?.isDirectory == true
        Button {
            if let node = change.current {
                model.select(Match(chain: [node]))
                if folder && change.previous?.isDirectory != true { model.lens = .contents }
            }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: folder ? "folder.fill" : "doc.fill").font(.title3).foregroundStyle(
                    Color.ice)
                VStack(alignment: .leading, spacing: 4) {
                    Text(change.id).font(.system(size: 14, weight: .medium)).truncationMode(.middle)
                    Text(
                        (change.previous.map { sizeText($0.bytes) } ?? "New") + "  →  "
                            + (change.current.map { sizeText($0.bytes) } ?? "Gone")
                    )
                    .font(.caption).foregroundStyle(Color.quiet)
                }.frame(maxWidth: .infinity, alignment: .leading)
                GeometryReader { geo in
                    Capsule().fill(.white.opacity(0.08))
                    Capsule().fill(tint).frame(
                        width: max(2, geo.size.width * Double(abs(change.delta)) / Double(maximum)))
                }.frame(maxWidth: 240).frame(height: 6)
                Text((change.delta > 0 ? "+" : "−") + sizeText(abs(change.delta)))
                    .monospacedDigit().foregroundStyle(tint).frame(width: 110, alignment: .trailing)
                Image(systemName: folder ? "chevron.right" : "info.circle").frame(width: 14).opacity(
                    change.current == nil ? 0 : 0.75)
            }.lineLimit(1).padding(12).background(
                .white.opacity(highlighted ? 0.09 : 0), in: .rect(cornerRadius: 12)
            )
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(change.current == nil)
            .onHover { highlighted = $0 }
            .contextMenu {
                if let node = change.current, let url = model.url(for: Match(chain: [node])) {
                    Button("Reveal in Finder") { model.reveal(url) }
                    Button("Copy Path") { model.copy(url) }
                }
            }
    }
}

struct SavedScans: View {
    @EnvironmentObject var model: Explorer
    @State private var visible = false
    var body: some View {
        Button {
            visible.toggle()
        } label: {
            HStack {
                Image(systemName: "clock.arrow.circlepath").foregroundStyle(Color.ice)
                Text("Manage saved scans…")
                Spacer()
                Image(systemName: "gearshape").foregroundStyle(Color.quiet)
            }.padding(.horizontal, 10).padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain).sheet(isPresented: $visible) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Saved scans").font(.headline)
                Toggle(
                    "Remember drive scans on this Mac",
                    isOn: Binding(get: { model.remember }, set: { model.setRemember($0) })
                )
                .toggleStyle(.switch)
                Text(
                    "Orbit saves names, sizes and scan details in your user cache for faster launches and comparisons. Folder scans and scans including cloud folders stay in memory."
                )
                Text("Turning this off clears saved scans. Use File → Full Scan to check everything again.")
                    .foregroundStyle(.secondary)
                if !model.cacheMessage.isEmpty { Text(model.cacheMessage).foregroundStyle(Color.ice) }
                HStack {
                    Button("Clear Saved Scans") { model.clearSnapshots() }
                    Spacer()
                    Button("Done") { visible = false }.keyboardShortcut(.defaultAction)
                }
            }.padding(24).frame(width: 420)
        }
    }
}
