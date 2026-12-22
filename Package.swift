// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Unreads",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "UnreadsCore"),
        .executableTarget(name: "Unreads", dependencies: ["UnreadsCore"]),
        .testTarget(name: "UnreadsCoreTests", dependencies: ["UnreadsCore"]),
    ]
)
