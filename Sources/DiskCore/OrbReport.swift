import Foundation

public enum OrbCategory: String, CaseIterable, Sendable {
    case volumes = "Volumes"
    case images = "Images"
    case containers = "Containers"
    case cache = "Build cache"
    case machines = "Linux machines"
}

public struct OrbItem: Sendable {
    public let name: String
    public let detail: String
    public let bytes: Int64?
    public let volume: String?

    public init(_ name: String, _ detail: String, _ bytes: Int64?, volume: String? = nil) {
        self.name = name
        self.detail = detail
        self.bytes = bytes.flatMap { $0 >= 0 ? $0 : nil }
        self.volume = volume
    }

    // Only map a Docker volume name, never a host path supplied by a daemon.
    public func folder(on mount: URL) -> URL? {
        guard let volume, mount.isFileURL, let first = volume.utf8.first,
            first >= 48 && first <= 57 || first >= 65 && first <= 90 || first >= 97 && first <= 122,
            volume.utf8.allSatisfy({
                (48...57).contains($0) || (65...90).contains($0)
                    || (97...122).contains($0) || [45, 46, 95].contains($0)
            })
        else { return nil }
        return mount.appendingPathComponent("docker/volumes", isDirectory: true)
            .appendingPathComponent(volume, isDirectory: true)
    }
}

public struct OrbGroup: Sendable, Identifiable {
    public let id: OrbCategory
    public let bytes: Int64?
    public let items: [OrbItem]

    public init(_ id: OrbCategory, _ bytes: Int64?, _ items: [OrbItem]) {
        self.id = id
        self.bytes = bytes.flatMap { $0 >= 0 ? $0 : nil }
        self.items = items.sorted {
            if $0.bytes == $1.bytes { return $0.name < $1.name }
            return ($0.bytes ?? -1) > ($1.bytes ?? -1)
        }
    }
}

public enum OrbReport {
    // Decode only the fields needed for display. Commands, environment,
    // build descriptions, labels and host mount paths never enter the model.
    private struct Usage<T: Decodable>: Decodable {
        let TotalSize: Int64?
        let Items: [T]?
    }
    private struct Image: Decodable {
        let Id: String?
        let RepoTags: [String]?
        let Size, SharedSize, Containers: Int64?
    }
    private struct Mount: Decodable {
        let `Type`, Name: String?
    }
    private struct Container: Decodable {
        let Id, State, Image: String?
        let Names: [String]?
        let SizeRw: Int64?
        let Mounts: [Mount]?
        var title: String {
            if let name = Names?.first, !name.isEmpty { return String(name.drop(while: { $0 == "/" })) }
            return shortId(Id)
        }
    }
    private struct Volume: Decodable {
        struct Stats: Decodable { let Size, RefCount: Int64? }
        let Name: String
        let UsageData: Stats?
    }
    private struct Cache: Decodable {
        let ID, `Type`: String?
        let InUse, Shared: Bool?
        let Size: Int64?
    }
    private struct Response: Decodable {
        let VolumeUsage: Usage<Volume>?
        let ContainerUsage: Usage<Container>?
        let ImageUsage: Usage<Image>?
        let BuildCacheUsage: Usage<Cache>?
        // Older versions return arrays and a de-duplicated layer total.
        let Volumes: [Volume]?
        let Containers: [Container]?
        let Images: [Image]?
        let BuildCache: [Cache]?
        let LayersSize: Int64?
    }
    private struct Machine: Decodable {
        let builtin: Bool?
        let name: String
        let state: String?
    }

    private static func shortId(_ value: String?) -> String {
        guard let value, !value.isEmpty else { return "Unnamed" }
        return String((value.hasPrefix("sha256:") ? value.dropFirst(7) : value[...]).prefix(12))
    }

    public static func machines(_ data: Data) throws -> OrbGroup {
        let records = try JSONDecoder().decode([Machine].self, from: data)
        return OrbGroup(
            .machines, nil,
            records.filter { $0.builtin != true }.map {
                OrbItem($0.name, $0.state?.capitalized ?? "Status unavailable", nil)
            })
    }

    public static func docker(_ data: Data) throws -> [OrbGroup] {
        let report = try JSONDecoder().decode(Response.self, from: data)
        let containers = report.ContainerUsage?.Items ?? report.Containers ?? []
        var users = [String: Set<String>]()
        for container in containers {
            for mount in container.Mounts ?? [] where mount.Type == "volume" {
                if let name = mount.Name { users[name, default: []].insert(container.title) }
            }
        }
        var groups = [OrbGroup]()
        func add(_ kind: OrbCategory, _ total: Int64?, _ items: [OrbItem], sum: Bool = true) {
            var bytes = total
            if total == nil && sum {
                var n: Int64 = 0
                for item in items {
                    guard let size = item.bytes, size <= Int64.max - n else {
                        groups.append(OrbGroup(kind, nil, items))
                        return
                    }
                    n += size
                }
                bytes = n
            }
            groups.append(OrbGroup(kind, bytes, items))
        }
        if report.VolumeUsage != nil || report.Volumes != nil {
            let volumes = report.VolumeUsage?.Items ?? report.Volumes ?? []
            add(
                .volumes, report.VolumeUsage?.TotalSize,
                volumes.map { v in
                    let links = users[v.Name, default: []].sorted()
                    var detail = "Container links unavailable"
                    if !links.isEmpty {
                        detail = "Used by " + links.joined(separator: ", ")
                    } else if let refs = v.UsageData?.RefCount, refs >= 0 {
                        detail = refs == 0 ? "No attached container" : "\(refs) container references"
                    }
                    return OrbItem(v.Name, detail, v.UsageData?.Size, volume: v.Name)
                })
        }
        if report.ContainerUsage != nil || report.Containers != nil {
            add(
                .containers, report.ContainerUsage?.TotalSize,
                containers.map { c in
                    OrbItem(
                        c.title, [c.State?.capitalized, c.Image].compactMap { $0 }.joined(separator: " · "),
                        c.SizeRw)
                })
        }
        if report.ImageUsage != nil || report.Images != nil {
            let images = report.ImageUsage?.Items ?? report.Images ?? []
            add(
                .images, report.ImageUsage?.TotalSize ?? report.LayersSize,
                images.map { i in
                    let tags = (i.RepoTags ?? []).filter { $0 != "<none>:<none>" }
                    var detail = tags.isEmpty ? "Untagged" : shortId(i.Id)
                    if let shared = i.SharedSize, shared > 0 {
                        detail += " · " + shared.formatted(.byteCount(style: .file)) + " shared"
                    }
                    if let count = i.Containers, count >= 0 {
                        detail += count == 1 ? " · 1 container" : " · \(count) containers"
                    }
                    return OrbItem(
                        tags.isEmpty ? shortId(i.Id) : tags.joined(separator: ", "), detail, i.Size)
                }, sum: false)
        }
        if report.BuildCacheUsage != nil || report.BuildCache != nil {
            let caches = report.BuildCacheUsage?.Items ?? report.BuildCache ?? []
            add(
                .cache, report.BuildCacheUsage?.TotalSize,
                caches.map { c in
                    var detail = c.Type ?? "Build layer"
                    if c.InUse == true { detail += " · In use" }
                    if c.Shared == true { detail += " · Shared" }
                    return OrbItem(shortId(c.ID), detail, c.Size)
                }, sum: false)
        }
        guard !groups.isEmpty else { throw CocoaError(.fileReadCorruptFile) }
        return groups.sorted { ($0.bytes ?? -1) > ($1.bytes ?? -1) }
    }
}
