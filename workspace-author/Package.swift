// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Munshi",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(name: "Munshi", path: "Sources/Munshi")
    ]
)
