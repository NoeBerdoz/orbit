// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Orbit",
    platforms: [.macOS("26.0")],
    targets: [
        .target(name: "DiskCore"),
        .executableTarget(name: "Orbit", dependencies: ["DiskCore"]),
        .testTarget(name: "DiskCoreTests", dependencies: ["DiskCore"])
    ]
)
