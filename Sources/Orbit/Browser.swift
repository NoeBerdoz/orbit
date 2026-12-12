import DiskCore
import SwiftUI

struct Browser: View {
    @EnvironmentObject var model: Explorer
    @FocusState var searching: Bool
    let root: DiskNode
    var usageNote: String {
        if model.path.count == 1, let disk = model.volumes.first(where: { $0.id == model.location?.volumeID })
        {
            let used = disk.total - disk.free
            let difference = used - root.bytes
            if difference > 0 {
                return
                    "\(sizeText(used)) used · \(sizeText(difference)) outside the scan, including system data, snapshots or inaccessible items."
            } else if difference < 0 {
                return
                    "\(sizeText(used)) used · Scanned files may share storage blocks, so their sizes can add up to more."
            }
        }
        return
            "Sizes reflect allocated files. System data, snapshots and shared blocks can affect disk usage."
    }
    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                Picker("View", selection: $model.lens) {
                    ForEach(
                        Lens.allCases.filter {
                            $0 != .changes || (model.location?.volumeID != nil && !model.includingCloud)
                        }, id: \.self
                    ) { lens in Text(lens.rawValue).tag(lens) }
                }.pickerStyle(.segmented).labelsHidden().controlSize(.regular).frame(maxWidth: 575)
                Spacer()
                HStack {
                    Image(systemName: "magnifyingglass")
                    TextField("Search by name", text: $model.query).textFieldStyle(.plain).focused($searching)
                        .onExitCommand {
                            model.query = ""
                            searching = false
                        }
                    if !model.query.isEmpty {
                        Button {
                            model.query = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                        }.buttonStyle(.plain).help("Clear search")
                    }
                }.padding(.horizontal, 13).frame(width: 155, height: 34).glassEffect()
                    .background(Button("Search") { searching = true }.keyboardShortcut("f").hidden())
            }
            if model.lens == .changes {
                Changes(root: root)
            } else if model.recursive {
                results
            } else if root.children.isEmpty, root.summarized > 0, let url = model.currentURL {
                Spacer()
                Text("Small items grouped · " + sizeText(root.bytes)).font(.title2)
                Button("Scan This Folder") { model.scan(Location(url)) }.buttonStyle(.glass).controlSize(
                    .large)
                Spacer()
            } else if root.children.isEmpty {
                ContentUnavailableView(
                    root.skipped > 0 ? "Unable to read this folder" : "Empty folder", systemImage: "folder",
                    description: Text(
                        root.skipped > 0
                            ? "Check access permissions, then rescan."
                            : "No files or folders were counted here."))
            } else {
                GeometryReader { proxy in
                    HStack(spacing: 24) {
                        let side = max(
                            210, min(proxy.size.height - 56, proxy.size.width * 0.53, proxy.size.width - 330))
                        VStack(spacing: 20) {
                            Spacer(minLength: 0)
                            DiskMap(root: root).padding(13).frame(width: side, height: side).background(
                                Soundings())
                            Text(
                                model.hover?.relativePath
                                    ?? (root.children.first.map {
                                        Double($0.bytes) < Double(root.bytes) * 0.00144
                                    } == true
                                        ? "Small items grouped · Browse the list"
                                        : "Click a segment to explore · Right-click a row for Finder")
                            )
                            .lineLimit(1).truncationMode(.middle).foregroundStyle(Color.quiet).frame(
                                width: side)
                            Spacer(minLength: 0)
                        }.frame(maxWidth: .infinity)
                        list(nil).frame(width: max(306, proxy.size.width * 0.43))
                    }
                }
            }
            HStack(spacing: 8) {
                Image(systemName: "info.circle")
                Text(
                    model.lens == .virtual
                        ? "Sparse images only use space for the data written to them. File length can be much larger. Guest mounts are excluded."
                        : model.lens == .changes
                            ? "Open a folder to trace changes or a file for details. Grouped and skipped items can affect totals."
                            : model.lens == .tools
                                ? "Matched by folder name. Right-click a row to reveal it in Finder."
                                : model.recursive
                                    ? "Up to 250 largest matches. Small items may be grouped. Right-click to reveal in Finder."
                                    : usageNote
                )
                .fixedSize(horizontal: false, vertical: true)
                Spacer()
            }.font(.system(size: 12)).foregroundStyle(Color.quiet)
        }
    }

    @ViewBuilder var results: some View {
        if let items = model.matches {
            if items.isEmpty && model.lens == .virtual && model.query.isEmpty {
                ContentUnavailableView(
                    "No virtual disks found", systemImage: "externaldrive",
                    description: Text(
                        root.skipped > 0
                            ? "Some locations couldn’t be read. Select the skipped count above for access options."
                            : "Try another drive or scan the folder where your virtual machine stores its files."
                    ))
            } else if items.isEmpty {
                ContentUnavailableView(
                    "No matches", systemImage: "magnifyingglass",
                    description: Text("Try another name or switch to Contents."))
            } else {
                list(items)
            }
        } else {
            Spacer()
            ProgressView("Searching…")
            Spacer()
        }
    }
    func list(_ items: [Match]?) -> some View {
        let count = items?.count ?? root.children.count
        return VStack(spacing: 8) {
            HStack {
                Text(items == nil ? "Breakdown" : (count == 1 ? "1 match" : "\(count) matches")).font(
                    .system(size: 15, weight: .semibold))
                Spacer()
                Text(model.lens == .virtual ? "HOST STORAGE" : "LARGEST FIRST").font(
                    .system(size: 10, design: .monospaced)
                ).tracking(1.2)
                    .foregroundStyle(Color.quiet)
            }.padding(.horizontal, 14).padding(.top, 13)
            Divider()
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(0..<count, id: \.self) { i in
                        let item = items?[i] ?? Match(chain: [root.children[i]])
                        ItemRow(item: item, index: i, root: root, recursive: items != nil)
                    }
                    if items == nil, root.summarized > 0, let url = model.currentURL {
                        Button("Scan here to show \(root.summarized.formatted()) smaller items") {
                            model.scan(Location(url))
                        }
                        .buttonStyle(.link).padding(10)
                    }
                }
            }.defaultScrollAnchor(.top).id(ObjectIdentifier(root)).padding(.bottom, 6)
        }.padding(.horizontal, 6).background(
            Color(rgb: 0x182e5e).opacity(0.35), in: RoundedRectangle(cornerRadius: 21)
        )
        .overlay(RoundedRectangle(cornerRadius: 21).stroke(.white.opacity(0.09)))
    }
}

struct ItemRow: View {
    @EnvironmentObject var model: Explorer
    let item: Match
    let index: Int
    let root: DiskNode
    let recursive: Bool
    var node: DiskNode { item.node }
    var unknown: Bool { item.unmeasured }
    var orbStorage: Bool { unknown && model.isOrbStorage(item) }
    var accessText: String {
        guard orbStorage else { return "Size unknown · Check access" }
        if let result = model.measurement { return sizeText(result.bytes) + " on Mac" }
        return "View Mac usage"
    }
    var title: String {
        if let label = item.diskLabel { return unknown ? label : label + " · " + node.name }
        if node.name == ".orbstack" && recursive { return "OrbStack · Configuration folder" }
        return node.name
    }
    var active: Bool { (recursive ? model.hover?.node : model.hover?.chain.first) === node }
    var body: some View {
        let color = recursive ? Color.ice : Color.rank(index)
        Button {
            model.select(item)
        } label: {
            HStack(spacing: 11) {
                Image(
                    systemName: orbStorage
                        ? "externaldrive.fill"
                        : unknown
                            ? "lock.fill"
                            : item.diskLabel != nil
                                ? "externaldrive.fill" : node.isDirectory ? "folder.fill" : "doc.fill"
                )
                .font(.system(size: 18)).foregroundStyle(color).frame(width: 23)
                VStack(spacing: 7) {
                    HStack {
                        Text(title).font(.system(size: 14, weight: .medium)).truncationMode(.middle)
                        if node.skipped > 0 && !unknown {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help(
                                "\(node.skipped) skipped")
                        }
                        Spacer(minLength: 4)
                        if unknown {
                            if recursive {
                                Text(accessText).foregroundStyle(
                                    orbStorage ? Color.ice : Color(rgb: 0xffc775))
                            }
                        } else {
                            if model.lens == .virtual, let length = node.logicalBytes {
                                Text(sizeText(length) + " file length").font(.caption).foregroundStyle(
                                    Color.quiet)
                            }
                            Text(
                                (node.skipped > 0 ? "≥ " : "") + sizeText(node.bytes)
                                    + (model.lens == .virtual ? " on disk" : "")
                            )
                            .monospacedDigit().foregroundStyle(.white.opacity(0.93))
                        }
                    }
                    if recursive {
                        Text(item.relativePath).font(.caption).foregroundStyle(Color.quiet).frame(
                            maxWidth: .infinity, alignment: .leading
                        ).truncationMode(.middle)
                    } else if unknown {
                        Text(accessText).font(.caption).foregroundStyle(
                            Color(rgb: 0xffc775)
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        HStack(spacing: 10) {
                            GeometryReader { geo in
                                Capsule().fill(.white.opacity(0.08))
                                Capsule().fill(color).frame(
                                    width: geo.size.width * Double(node.bytes) / Double(max(1, root.bytes)))
                            }.frame(height: 4)
                            Text(percent(node.bytes, root.bytes)).monospacedDigit().font(.caption)
                                .foregroundStyle(Color.quiet)
                        }
                    }
                }.lineLimit(1)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(
                    Color.quiet)
            }
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(.white.opacity(active ? 0.10 : 0), in: RoundedRectangle(cornerRadius: 13))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { inside in
            if inside { model.hover = item } else if model.hover?.node === node { model.hover = nil }
        }
        .contextMenu {
            if let url = model.url(for: item) {
                Button("Reveal in Finder") { model.reveal(url) }
                Button("Copy Path") { model.copy(url) }
                if node.isDirectory { Button("Scan This Folder") { model.scan(Location(url)) } }
            }
        }
    }
}
