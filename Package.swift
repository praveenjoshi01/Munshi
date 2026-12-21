// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Munshi",
    platforms: [.macOS(.v13)],
    targets: [
        // Platform-neutral rules shared with the future Windows, iPhone and Android apps (Foundation only).
        .target(name: "MunshiCore", path: "Sources/MunshiCore"),
        // The macOS menu-bar app.
        .executableTarget(name: "Munshi", dependencies: ["MunshiCore"], path: "Sources/Munshi"),
    ]
)
