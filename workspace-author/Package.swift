// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Munshi",
    platforms: [.macOS(.v13)],
    products: [
        .library(name: "MunshiCore", targets: ["MunshiCore"]),
        .executable(name: "Munshi", targets: ["Munshi"]),
    ],
    targets: [
        .target(name: "MunshiCore", path: "Sources/MunshiCore"),
        .executableTarget(name: "Munshi", dependencies: ["MunshiCore"], path: "Sources/Munshi"),
    ]
)
