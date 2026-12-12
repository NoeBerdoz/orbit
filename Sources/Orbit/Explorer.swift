import AppKit
import DiskCore
import SwiftUI

func sizeText(_ bytes: Int64) -> String {
    bytes.formatted(.byteCount(style: .file, allowedUnits: .all, spellsOutZero: false))
}

func percent(_ part: Int64, _ whole: Int64) -> String {
    (Double(part) / Double(max(whole, 1))).formatted(.percent.precision(.fractionLength(0...1)))
}

struct Location: Identifiable {
    let url: URL
    let title: String
    let volumeID: String?
    var id: String { url.path }
    init(_ url: URL, title: String? = nil, volumeID: String? = nil) {
        self.url = url
        self.title = title ?? url.lastPathComponent
        self.volumeID = volumeID
    }
    init(_ volume: DiskVolume) {
        self.init(volume.url, title: volume.name, volumeID: volume.id)
    }
}

@MainActor final class Explorer: ObservableObject {
    @Published var measurement: ImageMeasurement?
    @Published var checkingStorage = false
    @Published var storageProblem: String?

    func measureStorage() {
        guard !checkingStorage else { return }
        checkingStorage = true
        storageProblem = nil
        let sample = demo
        Task {
            defer { checkingStorage = false }
            do {
                let bytes: Int64
                if sample {
                    bytes = 41_000_000_000
                } else {
                    bytes = try await Task.detached(priority: .userInitiated) {
                        try GuestStorage.measure().bytes
                    }.value
                }
                measurement = ImageMeasurement(bytes: bytes, date: Date())
            } catch {
                let prefix = measurement == nil ? "" : "Showing the last measurement. "
                storageProblem =
                    prefix
                    + ((error as? POSIXError)?.code == .ENOENT
                        ? "Orbit couldn’t locate OrbStack’s storage on this Mac."
                        : "Orbit couldn’t check OrbStack’s storage. Access may be restricted.")
            }
        }
    }

    func isOrbStorage(_ item: Match) -> Bool {
        guard let url = url(for: item) else { return false }
        if demo { return item.diskLabel == "OrbStack" }
        if !item.node.isDirectory, item.diskLabel == "OrbStack",
            url.deletingLastPathComponent().lastPathComponent == "data" {
            return GuestStorage.isContainer(url.deletingLastPathComponent().deletingLastPathComponent())
        }
        return GuestStorage.isContainer(url)
    }

    @Published var selectedGuest: DiskVolume?
    @Published var volumes = [DiskVolume]()
    @Published var location: Location?
    @Published var path = [DiskNode]()
    @Published var progress: (count: Int, bytes: Int64, folder: String)?
    @Published var leaders: [(name: String, bytes: Int64)] = []
    @Published var finishedAt: Date?
    @Published var message = ""
    private var lastDrive: (id: String, snapshot: Snapshot, includingCloud: Bool)? {
        didSet {
            guard let lastDrive, lastDrive.id == startup?.id,
                let bytes = GuestStorage.savedBytes(in: lastDrive.snapshot.tree),
                (measurement?.date ?? .distantPast) < lastDrive.snapshot.date
            else { return }
            measurement = ImageMeasurement(
                bytes: bytes, date: lastDrive.snapshot.date)
            storageProblem = nil
        }
    }
    @Published var previous: Snapshot?
    @Published var activity = ""
    @Published var cacheMessage = ""
    @Published var remember = !UserDefaults.standard.bool(forKey: "DisableSavedScans")
    @Published var differences: [SizeChange] = []
    var baseline: DiskNode? {
        path.dropFirst().reduce(previous?.tree) { parent, node in
            parent?.children.first { $0.name == node.name && $0.isDirectory }
        }
    }
    func setRemember(_ enabled: Bool) {
        remember = enabled
        UserDefaults.standard.set(!enabled, forKey: "DisableSavedScans")
        if !enabled { clearSnapshots() } else { cacheMessage = "The next drive scan will be saved." }
    }
    func clearSnapshots() {
        if demo {
            cacheMessage = "Preview only. No saved scans."
            return
        }
        UserDefaults.standard.set(UUID().uuidString, forKey: "ClearGeneration")
        cacheMessage = "Clearing saved scans…"
        DispatchQueue.global(qos: .userInitiated).async {
            let result: String
            do {
                try SnapshotStore().clear()
                result = "Saved scans cleared. Open results stay in memory."
            } catch { result = "Could not clear saved scans. Check cache permissions." }
            DispatchQueue.main.async { self.cacheMessage = result }
        }
    }
    private(set) var started = Date()
    private(set) var lastActivity = Date()
    private var rateSample = (time: Date(), count: 0)

    private func updateProgress(_ count: Int, _ bytes: Int64, _ folder: String) {
        let now = Date()
        if count != progress?.count { lastActivity = now }
        let interval = now.timeIntervalSince(rateSample.time)
        if interval >= 1 {
            rate = Int(Double(count - rateSample.count) / interval)
            rateSample = (now, count)
        }
        progress = (count, bytes, folder)
    }

    @Published var rate = 0
    @Published var lens = Lens.contents { didSet { filter() } }
    @Published var query = "" { didSet { filter() } }
    @Published var matches: [Match]? = []
    @Published var hover: Match?
    @Published var file: Match?
    @Published var showSkipped = false
    @Published var includingCloud = false
    private var restoring = false
    private var monitor: VolumeMonitor?
    private var scanner: DiskScanner?
    private var filtering: Task<Void, Never>?
    private let queue = DispatchQueue(label: "Orbit.scan", qos: .userInitiated)
    var demo = false
    var node: DiskNode? { path.last }
    var recursive: Bool { lens != .contents || !query.isEmpty }
    var title: String { path.count > 1 ? node!.name : location?.title ?? "Orbit" }
    var currentURL: URL? {
        path.dropFirst().reduce(location?.url) { $0?.appendingPathComponent($1.name, isDirectory: true) }
    }
    func url(for match: Match) -> URL? {
        match.chain.reduce(currentURL) { $0?.appendingPathComponent($1.name, isDirectory: $1.isDirectory) }
    }
    func start() {
        guard location == nil, monitor == nil else { return }
        let args = CommandLine.arguments
        #if DEBUG
            if args.contains("--demo") {
                demo = true
                volumes = Sample.volumes
                if args.contains("--empty") {
                    message = "Choose a drive or folder to scan."
                } else {
                    scan(Location(volumes[0]))
                }
                return
            }
        #endif
        monitor = VolumeMonitor { [weak self] in self?.refreshVolumes() }
        refreshVolumes()
        if let i = args.firstIndex(of: "--folder"), i + 1 < args.count {
            let url = URL(fileURLWithPath: args[i + 1], isDirectory: true)
            if url.path == "/", let disk = startup {
                scan(Location(disk))
            } else if let guest = volumes.first(where: { $0.isGuest && $0.url.path == url.path }) {
                selectedGuest = guest
            } else {
                scan(Location(url))
            }
        } else {
            restoreAtLaunch()
        }
    }

    var startup: DiskVolume? {
        if demo { return volumes.first }
        return volumes.first { !$0.isGuest && ["/", "/System/Volumes/Data"].contains($0.url.path) }
    }

    // A launch is a request to view results. Only a user action starts a walk.
    private func restoreAtLaunch() {
        message = ""
        guard let disk = startup, remember, !disk.id.hasPrefix("/") else { return }
        restoring = true
        let generation = UserDefaults.standard.string(forKey: "ClearGeneration")
        queue.async { [weak self] in
            let saved = SnapshotStore().load(id: disk.id)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.restoring else { return }
                self.restoring = false
                guard let saved, self.remember, self.startup?.id == disk.id,
                    UserDefaults.standard.string(forKey: "ClearGeneration") == generation
                else { return }
                self.location = Location(disk)
                self.lastDrive = (disk.id, saved, false)
                self.finishedAt = saved.date
                self.activity = "Saved scan · " + saved.date.formatted(date: .abbreviated, time: .omitted)
                self.reset([saved.tree])
            }
        }
    }
    func refreshVolumes() {
        guard !demo else { return }
        let new = VolumeMonitor.volumes()
        if let target = location,
            volumes.contains(where: { disk in
                (target.volumeID == disk.id || target.id.hasPrefix(disk.url.path + "/"))
                    && !new.contains(where: { $0.id == disk.id })
            })
        {
            cancel()
            reset([])
            location = nil
            message = "Drive disconnected. Select a drive or folder."
        }
        if let saved = lastDrive, !new.contains(where: { $0.id == saved.id }) {
            lastDrive = nil
        }
        if volumes.contains(where: { $0.isGuest }), !new.contains(where: { $0.isGuest }) {
            measurement = nil
            storageProblem = nil
        }
        if let guest = selectedGuest { selectedGuest = new.first { $0.id == guest.id } }
        volumes = new
    }
    func openDrive(_ disk: DiskVolume) {
        if disk.isGuest {
            refreshVolumes()
            selectedGuest = volumes.first { $0.id == disk.id }
            return
        }
        if location?.volumeID == disk.id {
            if let root = path.first {
                lens = .contents
                reset([root])
                return
            }
            if progress != nil { return }
        }
        scan(Location(disk))
    }
    func choose(storage: URL? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Scan"
        if let storage {
            panel.directoryURL = storage.deletingLastPathComponent()
            panel.message = "Select \(storage.lastPathComponent) to try scanning that folder alone."
        }
        if panel.runModal() == .OK, let url = panel.url {
            if url.path == "/", let disk = startup {
                scan(Location(disk))
            } else if let guest = volumes.first(where: { $0.isGuest && $0.url.path == url.path }) {
                openDrive(guest)
            } else {
                scan(Location(url))
            }
        }
    }
    func cancel() {
        scanner?.cancel()
        scanner = nil
        progress = nil
        if node != nil { activity = "Refresh stopped" }
        message = "Scan stopped"
        if includingCloud, let saved = lastDrive, saved.id == location?.volumeID {
            includingCloud = saved.includingCloud
            activity = "Saved scan"
            reset([saved.snapshot.tree])
            finishedAt = saved.snapshot.date
        }
    }
    func scan(_ target: Location, includeCloud: Bool = false, force: Bool = false) {
        restoring = false
        let key = includeCloud ? nil : target.volumeID
        let memory =
            key != nil && key == lastDrive?.id && lastDrive?.includingCloud == false
            ? lastDrive?.snapshot : nil
        let preservePath = memory != nil && location?.id == target.id && !includingCloud
        let shouldSave = remember && key != nil && key?.first != "/"
        let generation = UserDefaults.standard.string(forKey: "ClearGeneration")
        let store = SnapshotStore {
            let defaults = UserDefaults.standard
            return !defaults.bool(forKey: "DisableSavedScans")
                && defaults.string(forKey: "ClearGeneration") == generation
        }
        cancel()
        includingCloud = includeCloud
        activity = ""
        previous = nil
        if target.volumeID != nil && memory == nil && !includeCloud { lastDrive = nil }
        location = target
        if !preservePath {
            reset(memory.map { [$0.tree] } ?? [])
        } else if lens == .changes {
            lens = .contents
        }
        finishedAt = memory?.date
        leaders = []
        rate = 0
        started = Date()
        rateSample = (started, 0)
        lastActivity = started
        message = ""
        #if DEBUG
            if demo {
                let tree = Sample.tree(target.title, cloudExcluded: target.volumeID != nil && !includeCloud)
                if !includeCloud && target.volumeID != nil {
                    let past = Sample.tree(target.title, cloudExcluded: true, past: true)
                    previous = Snapshot(
                        tree: past, date: Date().addingTimeInterval(-3600),
                        fullScan: Date().addingTimeInterval(-3600), cursor: nil)
                    activity = "Updated in 2.4s"
                }
                if CommandLine.arguments.contains("--scanning"), target.volumeID != nil {
                    let start = started
                    progress = (0, 0, target.title)
                    Task { [weak self] in
                        for step in 1...600 {
                            guard let self, self.started == start, self.progress != nil else { return }
                            let bytes = tree.bytes * Int64(step) / 600
                            self.leaders = tree.children.prefix(6).map {
                                ($0.name, $0.bytes * Int64(step) / 600)
                            }
                            self.updateProgress(step * 32_500, bytes, "/Example/Studio/Library/Caches")
                            try? await Task.sleep(for: .milliseconds(300))
                        }
                        guard let self, self.started == start, self.progress != nil else { return }
                        self.progress = nil
                        self.finishedAt = Date()
                        self.reset([tree])
                    }
                } else {
                    finishedAt = Date()
                    reset([tree])
                }
                return
            }
        #endif
        progress = (0, 0, target.title)
        let worker = DiskScanner(includeCloud: includeCloud)
        scanner = worker
        activity = "Checking saved scan"
        queue.async { [weak self] in
            let result = Result {
                try Refresh.run(
                    worker: worker, url: target.url, key: key, memory: memory,
                    store: shouldSave ? store : nil, force: force,
                    restore: { snapshot in
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.scanner === worker else { return }
                            if self.path.isEmpty { self.reset([snapshot.tree]) }
                            self.finishedAt = snapshot.date
                            if let id = key { self.lastDrive = (id, snapshot, false) }
                        }
                    },
                    phase: { phase in
                        DispatchQueue.main.async { [weak self] in
                            guard self?.scanner === worker else { return }
                            self?.activity = phase
                        }
                    },
                    preview: { totals in
                        let top = totals.filter { $0.value > 0 }.sorted { $0.value > $1.value }
                            .prefix(6).map { (name: $0.key, bytes: $0.value) }
                        DispatchQueue.main.async { [weak self] in
                            guard self?.scanner === worker else { return }
                            self?.leaders = top
                        }
                    }
                ) { count, bytes, folder in
                    DispatchQueue.main.async { [weak self] in
                        guard self?.scanner === worker else { return }
                        guard let self else { return }
                        self.updateProgress(count, bytes, folder)
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.scanner === worker else { return }
                self.scanner = nil
                self.progress = nil
                switch result {
                case .success(let result):
                    let snapshot = result.snapshot
                    self.finishedAt = snapshot.date
                    self.previous = result.previous
                    if let id = target.volumeID { self.lastDrive = (id, snapshot, includeCloud) }
                    let elapsed = result.seconds.formatted(.number.precision(.fractionLength(1)))
                    self.activity = (result.incremental ? "Updated" : "Scanned") + " in " + elapsed + "s"
                    if shouldSave && self.remember
                        && UserDefaults.standard.string(forKey: "ClearGeneration") == generation
                    {
                        self.cacheMessage =
                            result.saveFailed
                            ? "Could not save this scan." : "Latest drive scan saved on this Mac."
                    }
                    self.replaceTree(snapshot.tree)
                case .failure(let error):
                    self.activity = "Refresh failed"
                    self.message = error.localizedDescription
                }
                self.refreshVolumes()
            }
        }
    }
    // Keep the current folder and search when a background refresh finishes.
    private func replaceTree(_ root: DiskNode) {
        var next = [root]
        for folder in path.dropFirst() {
            guard let child = next.last?.children.first(where: { $0.isDirectory && $0.name == folder.name })
            else { break }
            next.append(child)
        }
        let old = path.first
        path = next
        file = nil
        hover = nil
        filter()
        if let old { queue.async { withExtendedLifetime(old) {} } }
    }
    func reset(_ next: [DiskNode]) {
        let old = path.first
        path = next
        if let old, old !== next.first {
            // Large trees can take time to release. Drop the last reference off the main thread.
            queue.async { withExtendedLifetime(old) {} }
        }
        file = nil
        hover = nil
        showSkipped = false
        let keepChanges = lens == .changes && next.first === old && previous != nil
        query = ""
        lens = keepChanges ? .changes : .contents
    }
    func select(_ item: Match) {
        if item.unmeasured {
            file = item
            return
        }
        if item.node.isDirectory { reset(path + item.chain) } else { file = item }
    }
    func back() {
        if lens == .changes && path.count > 1 && query.isEmpty {
            reset(Array(path.dropLast()))
        } else if recursive {
            query = ""
            lens = .contents
        } else if path.count > 1 {
            reset(Array(path.dropLast()))
        }
    }
    func filter() {
        filtering?.cancel()
        hover = nil
        differences = []
        guard let node, recursive else {
            matches = []
            return
        }
        matches = nil
        if lens == .changes {
            guard let baseline else {
                matches = []
                return
            }
            let term = query
            filtering = Task.detached(priority: .userInitiated) { [weak self] in
                let changes = SizeChange.compare(baseline, node, query: term)
                if !Task.isCancelled { await self?.publishChanges(changes) }
            }
            return
        }
        let lens = lens
        let query = query
        let ancestors = currentURL?.deletingLastPathComponent().pathComponents ?? []
        filtering = Task.detached(priority: .userInitiated) { [weak self] in
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(160)) }
            let result = lens.search(
                in: node, query: query, ancestors: ancestors, cancelled: { Task.isCancelled })
            guard !Task.isCancelled else { return }
            await self?.publish(result)
        }
    }
    private func publishChanges(_ changes: [SizeChange]) {
        guard !Task.isCancelled else { return }
        differences = changes
        matches = []
    }
    private func publish(_ results: [Match]) {
        if !Task.isCancelled { matches = results }
    }
    func reveal(_ url: URL) {
        let destination = url.path == "/System/Volumes/Data" ? URL(fileURLWithPath: "/") : url
        NSWorkspace.shared.activateFileViewerSelecting([destination])
    }
    func copy(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }
}
