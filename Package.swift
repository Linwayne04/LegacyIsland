// swift-tools-version: 5.7
// 使用 SwiftPM；部署目標為 Monterey，核心邏輯亦可在 Linux 測試。
import PackageDescription
let package = Package(
    name: "LegacyIsland",
    platforms: [.macOS(.v12)],
    products: [
        .library(name: "IslandCore", targets: ["IslandCore"]),
        .executable(name: "LegacyIsland", targets: ["LegacyIsland"]),
        .executable(name: "islandctl", targets: ["islandctl"]),
        .executable(name: "rmresearch", targets: ["rmresearch"])
    ],
    targets: [
        .target(name: "IslandCore"),
        .executableTarget(name: "LegacyIsland", dependencies: ["IslandCore"]),
        .executableTarget(name: "islandctl", dependencies: ["IslandCore"]),
        .executableTarget(name: "rmresearch", dependencies: ["IslandCore"]),
        .testTarget(name: "IslandCoreTests", dependencies: ["IslandCore"])
    ]
)
