import DiskCore
import SwiftUI

@main
struct OrbitApp: App {
    @StateObject private var model = Explorer()
    var body: some Scene {
        Window("Orbit", id: "main") {
            Dashboard().environmentObject(model)
                .frame(minWidth: 990, minHeight: 652)
                .preferredColorScheme(.dark)
                .onAppear { model.start() }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1190, height: 760)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Scan Folder…") { model.choose() }.keyboardShortcut("o")
                Button("Rescan") { if let location = model.location { model.scan(location) } }
                    .keyboardShortcut("r").disabled(model.location == nil || model.progress != nil)
                Button("Full Scan") { if let target = model.location { model.scan(target, force: true) } }
                    .keyboardShortcut("r", modifiers: [.command, .shift]).disabled(
                        model.location == nil || model.progress != nil)
                Button("Back") { model.back() }.keyboardShortcut("[")
                    .disabled(model.path.count < 2 && !model.recursive)
                Button("Reveal in Finder") {
                    if let url = model.currentURL { model.reveal(url) }
                }.keyboardShortcut("f", modifiers: [.command, .shift]).disabled(model.node == nil)
            }
        }
    }
}

struct ToolbarGlass: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white.opacity(configuration.isPressed ? 0.6 : 0.96))
            .padding(.horizontal, 14).padding(.vertical, 5)
            .contentShape(Capsule()).glassEffect(.regular.interactive(), in: .capsule)
    }
}

struct Dashboard: View {
    @State private var showCloud = false
    @EnvironmentObject var model: Explorer
    var body: some View {
        HStack(spacing: 0) {
            Sidebar().frame(width: 237).padding(12)
            VStack(spacing: 20) {
                if model.location != nil { header }
                if let root = model.node {
                    Browser(root: root)
                } else {
                    status
                }
            }.padding(.leading, 14).padding(.trailing, 30).padding(.top, 36).padding(.bottom, 24)
        }
        .background { Waterline().equatable().ignoresSafeArea() }
        .tint(.ice)
        .sheet(item: $model.selectedGuest) { disk in GuestVolume(disk: disk) }
        .sheet(isPresented: Binding(get: { model.file != nil }, set: { if !$0 { model.file = nil } })) {
            if let match = model.file, match.unmeasured || model.lens == .virtual, model.isOrbStorage(match) {
                GuestVolume(disk: model.volumes.first { $0.isGuest })
            } else if let match = model.file, let url = model.url(for: match) {
                VStack(spacing: 18) {
                    let blocked = match.unmeasured
                    Image(systemName: blocked ? "lock.fill" : "doc.fill").font(.largeTitle).foregroundStyle(
                        Color.ice)
                    Text(match.diskLabel ?? match.node.name).font(.title2.weight(.semibold)).textSelection(
                        .enabled)
                    if blocked {
                        Text("Size unknown").font(.headline).foregroundStyle(Color(rgb: 0xffc775))
                        Text(
                            "Orbit couldn’t read this location completely. Choose the folder to try a separate scan. If access is still blocked, you can allow Orbit in System Settings → Privacy & Security → Full Disk Access, then reopen Orbit and run File → Full Scan."
                        )
                        if match.diskLabel == "OrbStack" {
                            Text(
                                "You can also check Storage in OrbStack settings. Its mounted guest files share the same disk image."
                            )
                            .foregroundStyle(Color.quiet)
                        }
                    } else {
                        Text(sizeText(match.node.bytes) + " on disk").font(.headline)
                        if let length = match.node.logicalBytes {
                            Text(
                                "The file length is \(sizeText(length)). Sparse or compressed files can occupy much less space on this Mac."
                            )
                            .foregroundStyle(Color.quiet)
                        }
                    }
                    Text(url.path).textSelection(.enabled).foregroundStyle(.secondary)
                    HStack {
                        Button("Close") { model.file = nil }.keyboardShortcut(.cancelAction)
                        Spacer()
                        Button("Copy Path") { model.copy(url) }
                        if blocked {
                            Button("Choose Folder…") {
                                model.file = nil
                                if !model.demo { model.choose(storage: url) }
                            }.keyboardShortcut(.defaultAction)
                        } else {
                            Button("Reveal in Finder") {
                                model.file = nil
                                model.reveal(url)
                            }.keyboardShortcut(.defaultAction)
                        }
                    }
                }.padding(26).frame(width: 480)
            }
        }
    }
    var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button {
                    model.back()
                } label: {
                    Image(systemName: "chevron.left").frame(width: 18, height: 21)
                }
                .buttonStyle(.glass).disabled(model.path.count < 2 && !model.recursive).help("Back")
                if model.path.count > 1 {
                    ForEach(Array(model.path.indices.dropLast().suffix(3)), id: \.self) { i in
                        Button(i == 0 ? model.location!.title : model.path[i].name) {
                            model.reset(Array(model.path.prefix(i + 1)))
                        }
                        .buttonStyle(.plain).lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.right").font(.caption2)
                    }
                } else {
                    Text(
                        model.includingCloud
                            ? "Including cloud folders"
                            : (model.location?.volumeID == nil ? "Folder" : "Local storage")
                    ).lineLimit(1)
                }
                Spacer()
                if let root = model.path.first, !root.cloudFolders.isEmpty, let target = model.location {
                    Button {
                        showCloud.toggle()
                    } label: {
                        Label("Cloud excluded", systemImage: "icloud.slash").padding(.vertical, 4)
                    }
                    .buttonStyle(ToolbarGlass())
                    .popover(isPresented: $showCloud) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Cloud folders excluded").font(.headline)
                            Text(
                                "These folders and their local copies are excluded. Orbit measures space on this Mac without opening files. Your provider may fetch folder listings, which can take minutes."
                            )
                            ScrollView {
                                VStack(alignment: .leading, spacing: 12) {
                                    ForEach(root.cloudFolders, id: \.self) { path in
                                        let url = URL(fileURLWithPath: path, isDirectory: true)
                                        Button {
                                            showCloud = false
                                            model.scan(Location(url))
                                        } label: {
                                            Label(
                                                "Scan "
                                                    + path.replacingOccurrences(
                                                        of: "/System/Volumes/Data/", with: "/"),
                                                systemImage: "icloud"
                                            )
                                            .lineLimit(2).truncationMode(.middle)
                                        }.buttonStyle(.link)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.frame(height: min(136, CGFloat(root.cloudFolders.count) * 41))
                            Button("Rescan Including Cloud Folders") {
                                showCloud = false
                                model.scan(target, includeCloud: true)
                            }.buttonStyle(ToolbarGlass())
                        }.padding(20).frame(width: 380)
                    }
                }
                if let url = model.currentURL, model.node != nil {
                    Button {
                        model.reveal(url)
                    } label: {
                        Label(
                            model.path.count == 1 && model.location?.volumeID != nil
                                ? "Reveal Drive" : "Reveal Folder", systemImage: "folder"
                        ).padding(.vertical, 4)
                    }
                    .buttonStyle(ToolbarGlass())
                }
                if model.node != nil && model.progress != nil {
                    Button("Stop Refresh") { model.cancel() }.buttonStyle(ToolbarGlass())
                } else if let target = model.location, model.progress == nil {
                    Button {
                        model.scan(target)
                    } label: {
                        Label("Rescan", systemImage: "arrow.clockwise").padding(.vertical, 4)
                    }
                    .buttonStyle(ToolbarGlass())
                }
            }.foregroundStyle(.primary)
            HStack(alignment: .lastTextBaseline) {
                Text(model.title).font(.system(size: 34, weight: .semibold)).lineLimit(1).truncationMode(
                    .middle
                )
                .help(model.currentURL?.path ?? "")
                Spacer()
                if let root = model.node {
                    if model.progress != nil {
                        ProgressView().controlSize(.small)
                        Text("Saved view · " + model.activity + "…").foregroundStyle(Color.ice)
                    } else {
                        Text(
                            "\(root.count.formatted()) items · \(model.activity) · \(model.finishedAt?.formatted(date:.omitted,time:.shortened) ?? "")"
                        )
                        .foregroundStyle(Color.quiet).lineLimit(1).help(model.message)
                    }
                    if root.skipped > 0 {
                        Button {
                            model.showSkipped.toggle()
                        } label: {
                            Label(
                                "\(root.skipped.formatted()) skipped", systemImage: "exclamationmark.triangle"
                            )
                            .foregroundStyle(Color(rgb: 0xffc775))
                        }.buttonStyle(.plain).popover(isPresented: $model.showSkipped) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Partial scan").font(.headline)
                                Text(
                                    "Some items couldn’t be read. They may be protected, too deeply nested or changed during the scan. For broader access, add Orbit in System Settings → Privacy & Security → Full Disk Access, then quit and reopen Orbit."
                                )
                            }.padding().frame(width: 310)
                        }
                    }
                }
            }
        }
    }
    var status: some View {
        VStack(spacing: 20) {
            Spacer()
            if model.location == nil, let disk = model.startup {
                Image(systemName: "internaldrive.fill").font(.system(size: 52)).foregroundStyle(Color.ice)
                Text("Explore your storage").font(.largeTitle.weight(.semibold))
                Text(
                    "Start a drive scan or choose a single folder. macOS may ask for access to protected locations during a scan."
                )
                .foregroundStyle(Color.quiet).multilineTextAlignment(.center).frame(maxWidth: 400)
                if !model.message.isEmpty && !model.demo { Text(model.message) }
                Button("Scan " + disk.name) { model.openDrive(disk) }
                    .buttonStyle(.borderedProminent).tint(Color.cobalt).foregroundStyle(.white).controlSize(
                        .large)
                Button("Choose Folder…") { model.choose() }.buttonStyle(.glass)
            } else if let progress = model.progress {
                ScanView(count: progress.count, bytes: progress.bytes, folder: progress.folder)
            } else {
                Image(systemName: "externaldrive").font(.largeTitle)
                Text(model.message).font(.title2).multilineTextAlignment(.center)
                if let location = model.location {
                    Button("Scan Again") { model.scan(location) }.buttonStyle(.glassProminent).controlSize(
                        .large)
                }
                Button("Choose Folder…") { model.choose() }.buttonStyle(.glass)
            }
            Spacer()
        }.frame(maxWidth: .infinity)
    }
}

struct Sidebar: View {
    @EnvironmentObject var model: Explorer
    let places = [
        ("Home", "house", ""), ("Downloads", "arrow.down.circle", "Downloads"),
        ("Library", "books.vertical", "Library"), ("Caches", "shippingbox", "Library/Caches"),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 42, height: 42)
                Text("Orbit").font(.custom("Georgia-Italic", size: 33)).tracking(-1.3)
            }.padding(.top, 26).padding(.leading, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 6) {
                    section("Drives")
                    ForEach(model.volumes.filter { !$0.isGuest }) { disk in
                        Button {
                            model.openDrive(disk)
                        } label: {
                            VStack(alignment: .leading, spacing: 10) {
                                Label(
                                    disk.name,
                                    systemImage: disk.isInternal ? "internaldrive.fill" : "externaldrive.fill"
                                )
                                .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                                GeometryReader { geo in
                                    Capsule().fill(.white.opacity(0.14))
                                    Capsule().fill(
                                        LinearGradient(
                                            colors: [.crest, Color(rgb: 0x91bfff)], startPoint: .leading,
                                            endPoint: .trailing)
                                    )
                                    .frame(
                                        width: geo.size.width
                                            * (1 - Double(disk.free) / Double(max(disk.total, 1))))
                                }.frame(height: 5)
                                Text("\(sizeText(disk.free)) free of \(sizeText(disk.total))").font(
                                    .system(size: 12)
                                ).foregroundStyle(.white.opacity(0.85))
                            }.padding(13).background(selection(model.location?.volumeID == disk.id))
                        }.buttonStyle(.plain).help("Scan \(disk.name)")
                    }
                    if model.volumes.contains(where: { $0.isGuest }) {
                        section("App storage").padding(.top, 10)
                        ForEach(model.volumes.filter { $0.isGuest }) { disk in
                            Button {
                                model.openDrive(disk)
                            } label: {
                                HStack {
                                    Image(systemName: "externaldrive.fill").foregroundStyle(Color.ice)
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text(disk.name).font(.headline)
                                        if let result = model.measurement {
                                            Text(sizeText(result.bytes) + " on this Mac")
                                                .font(.caption.weight(.medium)).foregroundStyle(Color.ice)
                                        } else {
                                            Text("View Mac usage").font(.caption).foregroundStyle(Color.quiet)
                                        }
                                    }
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right").font(.caption)
                                }.padding(12).background(selection(model.selectedGuest?.id == disk.id))
                            }.buttonStyle(.plain).help("View OrbStack storage on this Mac")
                        }
                    }
                    section("Quick scans").padding(.top, 16)
                    ForEach(places, id: \.0) { place in
                        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(
                            place.2, isDirectory: true)
                        Button {
                            model.scan(Location(url, title: place.0))
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: place.1).frame(width: 20).foregroundStyle(Color.ice)
                                Text(place.0)
                                Spacer()
                            }.font(.system(size: 14, weight: .medium)).padding(11).background(
                                selection(model.location?.url.path == url.path))
                        }.buttonStyle(.plain).help("Scan \(place.0)")
                    }
                }
            }
            SavedScans()
            Button {
                model.choose()
            } label: {
                Label("Scan Folder…", systemImage: "folder.badge.plus").frame(maxWidth: .infinity).padding(
                    .vertical, 5)
            }.buttonStyle(ToolbarGlass())
        }
        .padding(14).glassEffect(.regular, in: .rect(cornerRadius: 25))
    }
    func section(_ title: String) -> some View {
        Text(title.uppercased()).tracking(1.6).font(.system(size: 11, weight: .medium, design: .monospaced))
            .foregroundStyle(Color.quiet).padding(
                .horizontal, 12
            ).padding(.bottom, 5)
    }
    func selection(_ active: Bool) -> some View {
        RoundedRectangle(cornerRadius: 14).fill(active ? Color.cobalt.opacity(0.45) : Color.clear)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(active ? 0.14 : 0)))
    }
}
