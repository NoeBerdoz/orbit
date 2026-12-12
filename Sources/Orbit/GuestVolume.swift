import DiskCore
import SwiftUI

struct ImageMeasurement {
    let bytes: Int64
    let date: Date
}

struct GuestVolume: View {
    @EnvironmentObject var model: Explorer
    @Environment(\.dismiss) private var dismiss
    let disk: DiskVolume?
    @State private var launchFailed = false

    @State private var groups = [OrbGroup]()
    @State private var category: OrbCategory?
    @State private var filter = ""
    @State private var selected: OrbItem?
    @State private var loading = true
    @State private var reportError: String?
    @State private var request = 0

    private var current: OrbGroup? { groups.first { $0.id == category } ?? groups.first }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                Label("OrbStack", systemImage: "externaldrive.fill").font(.title2.weight(.semibold))
                Spacer()
                if disk != nil && selected == nil {
                    Button("Show in Finder") {
                        if !model.demo, let disk { NSWorkspace.shared.open(disk.url) }
                    }
                }
                if selected == nil {
                    Button("Refresh") {
                        model.refreshVolumes()
                        model.measureStorage()
                        request += 1
                    }.disabled(loading || model.checkingStorage)
                }
                Button("Done") { dismiss() }
                    .buttonStyle(.borderedProminent).tint(Color.cobalt).foregroundStyle(.white)
                    .keyboardShortcut(.cancelAction)
            }
            if let selected, let disk, let url = selected.folder(on: disk.url) {
                HStack {
                    Button {
                        self.selected = nil
                    } label: {
                        Label("Volumes", systemImage: "chevron.left")
                    }
                    Text(selected.name).font(.title3.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                        .textSelection(.enabled)
                }
                Text(selected.detail).foregroundStyle(Color.quiet).lineLimit(2).textSelection(.enabled)
                VolumeContents(url: url, demo: model.demo).id(url).frame(maxHeight: .infinity)
            } else {
                summary
                if let message = model.storageProblem {
                    Text(message).foregroundStyle(Color(rgb: 0xffc775))
                }
                if disk != nil {
                    if loading {
                        VStack(spacing: 12) {
                            ProgressView()
                            Text("Checking volumes, images and containers…")
                            Text("You can close this window to stop.").foregroundStyle(Color.quiet)
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if let current {
                        HStack(alignment: .top, spacing: 18) {
                            categories.frame(width: 224)
                            VStack(alignment: .leading, spacing: 10) {
                                items(current)
                            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        }.frame(maxHeight: .infinity)
                    } else {
                        ContentUnavailableView(
                            "Storage details unavailable", systemImage: "externaldrive.badge.questionmark",
                            description: Text(
                                "Check that OrbStack and its Docker engine are running, then refresh."))
                    }
                } else {
                    ContentUnavailableView(
                        "OrbStack isn’t mounted", systemImage: "externaldrive",
                        description: Text(
                            "Open OrbStack, then select it under App storage to explore its contents."))
                }
                HStack {
                    if let reportError {
                        Text(reportError).foregroundStyle(Color(rgb: 0xffc775))
                    } else if disk != nil {
                        Text("Docker sizes can overlap and differ from Mac usage. Don’t add them together.")
                            .foregroundStyle(Color.quiet)
                    }
                    Spacer(minLength: 0)
                    if model.storageProblem != nil || reportError != nil || category == .machines
                        || disk == nil
                    {
                        Button("Open OrbStack") {
                            guard !model.demo else { return }
                            let app = NSWorkspace.shared.urlForApplication(
                                withBundleIdentifier: "dev.kdrag0n.MacVirt")
                            launchFailed = app.map { NSWorkspace.shared.open($0) } != true
                        }
                        if launchFailed { Text("Open from Spotlight.").foregroundStyle(Color.quiet) }
                    }
                }.font(.system(size: 12))
            }
        }.padding(22).frame(width: 824, height: 572)
            .onAppear { if model.storageProblem == nil { model.measureStorage() } }
            .task(id: request) { await loadReport() }
    }

    private var summary: some View {
        HStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 5) {
                Text("OrbStack usage on this Mac").font(.headline)
                if let result = model.measurement {
                    Text(sizeText(result.bytes)).font(.system(size: 31, weight: .semibold)).monospacedDigit()
                    Text("Measured " + result.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption).foregroundStyle(Color.quiet)
                } else if model.checkingStorage {
                    ProgressView("Checking storage…").controlSize(.small)
                } else {
                    Text("Unavailable").foregroundStyle(Color.quiet)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if let disk, disk.total > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Inside OrbStack").font(.headline)
                        Spacer()
                        Text(sizeText(disk.total - disk.free) + " of " + sizeText(disk.total))
                    }
                    ProgressView(value: Double(disk.total - disk.free), total: Double(disk.total)).tint(
                        Color.ice)
                    Text(
                        "Mac usage can be higher due to disk overhead or lower due to compression. This virtual figure may be out of date."
                    )
                    .font(.caption).foregroundStyle(Color.quiet).fixedSize(horizontal: false, vertical: true)
                }.frame(width: 384)
            }
        }.padding(.horizontal, 20).frame(height: 103)
            .background(
                LinearGradient(
                    colors: [Color.cobalt.opacity(0.34), Color.ice.opacity(0.09)],
                    startPoint: .leading, endPoint: .trailing), in: .rect(cornerRadius: 18))
    }

    private var categories: some View {
        VStack(spacing: 5) {
            ForEach(groups) { group in
                let active = group.id == current?.id
                Button {
                    category = group.id
                    filter = ""
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(group.id.rawValue).fontWeight(.medium)
                            Spacer(minLength: 3)
                            Text(
                                group.bytes.map(sizeText)
                                    ?? (group.id == .machines ? group.items.count.formatted() : "—")
                            )
                            .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        }
                        if let bytes = group.bytes {
                            GeometryReader { box in
                                let peak = groups.compactMap(\.bytes).max() ?? 1
                                Capsule().fill(.white.opacity(0.11))
                                Capsule().fill(group.id.ink)
                                    .frame(width: box.size.width * Double(bytes) / Double(max(1, peak)))
                            }.frame(height: 5)
                        }
                    }.padding(12).frame(height: 56)
                        .background(
                            active ? Color.cobalt.opacity(0.31) : .white.opacity(0.045),
                            in: .rect(cornerRadius: 12)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12).stroke(
                                active ? Color.ice.opacity(0.7) : .clear)
                        )
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func items(_ group: OrbGroup) -> some View {
        let shown =
            filter.isEmpty
            ? group.items
            : group.items.filter {
                $0.name.localizedCaseInsensitiveContains(filter)
                    || $0.detail.localizedCaseInsensitiveContains(filter)
            }
        HStack {
            Text(group.id.rawValue).font(.title3.weight(.semibold))
            Text(shown.count.formatted()).foregroundStyle(Color.quiet)
            Spacer()
            TextField("Search", text: $filter).textFieldStyle(.roundedBorder).frame(width: 165)
                .onExitCommand { filter = "" }
        }
        Text(group.id.hint).font(.system(size: 12)).foregroundStyle(Color.quiet)
            .fixedSize(horizontal: false, vertical: true)
        if shown.isEmpty {
            ContentUnavailableView(filter.isEmpty ? "No items" : "No matches", systemImage: "magnifyingglass")
        } else {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(shown.indices, id: \.self) { i in
                        let item = shown[i]
                        let canExplore = disk.flatMap { item.folder(on: $0.url) } != nil
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                                Text(item.detail).font(.caption).foregroundStyle(Color.quiet)
                                    .lineLimit(2).truncationMode(.middle)
                            }.help(item.name + "\n" + item.detail)
                            Spacer(minLength: 0)
                            if group.id != .machines {
                                Text(item.bytes.map(sizeText) ?? "Unknown").monospacedDigit().fixedSize()
                            }
                            if canExplore {
                                Button("Explore") { selected = item }.buttonStyle(.borderedProminent)
                                    .tint(Color.cobalt).foregroundStyle(.white)
                                    .accessibilityLabel("Explore " + item.name)
                                    .help("Scan folders inside this volume")
                            }
                        }.padding(10).background(.white.opacity(0.05), in: .rect(cornerRadius: 12))
                            .contextMenu {
                                Button("Copy Name") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(item.name, forType: .string)
                                }
                            }
                    }
                }
            }.id(group.id.rawValue + filter)
        }
    }

    private func loadReport() async {
        guard disk != nil else {
            loading = false
            return
        }
        reportError = nil
        loading = true
        #if DEBUG
            if model.demo {
                groups = Sample.orbGroups
                loading = false
                return
            }
        #endif
        async let linux = try? OrbReader.machines()
        var results = [OrbGroup]()
        var message: String?
        do {
            results = try await OrbReader.docker()
        } catch OrbReader.Failure.timedOut {
            message = "Docker took over a minute. Refresh to try again."
        } catch {
            message = "Docker usage is unavailable. Check OrbStack and refresh."
        }
        if let machines = await linux {
            results.append(machines)
        } else if message == nil {
            message = "Linux machine list unavailable. Docker usage is shown."
        }
        guard !Task.isCancelled else { return }
        groups = results
        reportError = message
        if !results.contains(where: { $0.id == category }) {
            category = nil
            filter = ""
        }
        loading = false
    }
}

extension OrbCategory {
    fileprivate var ink: Color {
        switch self {
        case .volumes: return .ice
        case .images: return Color.rank(2)
        case .containers: return Color.rank(3)
        case .cache: return Color.rank(4)
        case .machines: return .quiet
        }
    }
    fileprivate var hint: String {
        switch self {
        case .volumes: return "Persistent data, largest first. Explore scans one volume’s folders."
        case .images:
            return "Image sizes include shared layers. Docker counts them once in the category total."
        case .containers:
            return "Files written inside each container. Images and mounted volumes are listed separately."
        case .cache:
            return "Build layers can share storage with images. Entries show their short IDs and type."
        case .machines:
            return
                "OrbStack lists machine status without individual disk sizes. Open OrbStack for more details."
        }
    }
}
