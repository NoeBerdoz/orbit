#if DEBUG
    import DiskCore
    import Foundation

    enum Sample {
        static let orbGroups: [OrbGroup] = [
            OrbGroup(
                .volumes, 19_800_000_000,
                [
                    OrbItem("studio_data", "Used by studio-db", 18_000_000_000, volume: "studio_data"),
                    OrbItem("preview_cache", "No attached container", 1_800_000_000, volume: "preview_cache"),
                ]),
            OrbGroup(
                .images, 12_000_000_000,
                [
                    OrbItem("studio/preview:latest", "2 GB shared · 1 container", 9_000_000_000),
                    OrbItem("postgres:17", "2 GB shared · 1 container", 5_000_000_000),
                ]),
            OrbGroup(
                .cache, 4_000_000_000,
                [
                    OrbItem("7af8ff172c1b", "Build layer · Shared", 4_000_000_000)
                ]),
            OrbGroup(
                .containers, 84_000_000,
                [
                    OrbItem("studio-db", "Running · postgres:17", 84_000_000)
                ]),
            OrbGroup(.machines, nil, [OrbItem("Studio Linux", "Stopped", nil)]),
        ]
        static let volumes =
            ["Macintosh HD", "Archive SSD"].enumerated().map { i, name in
                DiskVolume(
                    id: name, name: name, url: URL(fileURLWithPath: "/Example/\(name)"),
                    total: 2_000_000_000_000,
                    free: i == 0 ? 248_000_000_000 : 980_000_000_000, isInternal: i == 0)
            } + [
                DiskVolume(
                    id: "guest", name: "OrbStack",
                    url: URL(fileURLWithPath: "/Example/OrbStack"), total: 512_000_000_000,
                    free: 474_000_000_000, isInternal: false, isGuest: true)
            ]
        static func tree(_ title: String, cloudExcluded: Bool, past: Bool = false) -> DiskNode {
            let names = [
                ["Users", "Applications", "Library", "private", "System", "opt", "usr", "Volumes", "Other"],
                ["Studio", "Shared", "Guest", "Sample", "Public"],
                ["Library", "Projects", "Downloads", "Movies", ".codex", "Documents", "Music"],
                ["Caches", "Application Support", "node_modules", "DerivedData", "Models", "Logs"],
            ]
            func build(_ name: String, _ size: Int64, _ depth: Int, _ seed: Int) -> DiskNode {
                if depth == 4 { return DiskNode(name: name + ".bin", bytes: size, isDirectory: false) }
                let ratios =
                    depth == 0
                    ? [50, 19, 12, 8, 5, 3, 2, 1]
                    : [[72, 20, 8], [48, 25, 15, 8, 4], [90, 10], [38, 26, 17, 14, 5]][seed % 4]
                var children = ratios.enumerated().map { i, w in
                    let adjustments: [Int64] = [-36, 4, -6, 0, 0, -1, 0, 0]
                    let extra = past && depth == 0 ? adjustments[i] * 1_000_000_000 : 0
                    return build(names[depth][i], size * Int64(w) / 100 + extra, depth + 1, seed * 3 + i + 1)
                }
                if depth == 3 && seed == 13 {
                    let denied = DiskNode(name: "TEAM.dev.orbstack", bytes: 0, isDirectory: true, skipped: 1)
                    let disk = DiskNode(
                        name: "Docker.raw", bytes: 42_000_000_000, isDirectory: false,
                        logicalBytes: 1_000_000_000_000)
                    children[0] = DiskNode(
                        name: "Containers", bytes: disk.bytes, isDirectory: true,
                        children: [disk], count: 1)
                    children.append(
                        DiskNode(
                            name: "Group Containers", bytes: 0, isDirectory: true,
                            children: [denied], count: 1, skipped: 1))
                    children.append(DiskNode(name: "Studio.vdi", bytes: 14_000_000_000, isDirectory: false))
                    children.sort { $0.bytes > $1.bytes }
                }
                if !cloudExcluded && depth == 3 && seed == 13 {
                    for (folder, allocated) in [
                        ("CloudStorage", Int64(24_000_000_000)), ("Mobile Documents", Int64(4_000_000_000)),
                    ] {
                        let file = DiskNode(name: "Footage.mov", bytes: allocated, isDirectory: false)
                        children.append(
                            DiskNode(
                                name: folder, bytes: allocated, isDirectory: true, children: [file], count: 1)
                        )
                    }
                    children.sort { $0.bytes > $1.bytes }
                }
                return DiskNode(
                    name: name, bytes: children.reduce(0) { $0 + $1.bytes }, isDirectory: true,
                    children: children,
                    count: children.reduce(0) { $0 + $1.count + 1 },
                    skipped: children.reduce(0) { $0 + $1.skipped },
                    cloudFolders: depth == 0 && cloudExcluded
                        ? [
                            "/Example/Users/Studio/Library/CloudStorage",
                            "/Example/Users/Studio/Library/Mobile Documents",
                        ] : [])
            }
            return build(title, title == "Archive SSD" ? 980_000_000_000 : 1_620_000_000_000, 0, 0)
        }
    }
#endif
