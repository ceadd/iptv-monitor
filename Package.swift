// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IPTVMonitor",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "IPTVMonitorCore"),
        .target(name: "IPTVMonitorUI", dependencies: ["IPTVMonitorCore"]),
        .executableTarget(name: "IPTVMonitor", dependencies: ["IPTVMonitorCore", "IPTVMonitorUI"]),
        // Renders README screenshots with fictional demo data: swift run Screenshots
        .executableTarget(name: "Screenshots", dependencies: ["IPTVMonitorCore", "IPTVMonitorUI"]),
        .testTarget(name: "IPTVMonitorCoreTests", dependencies: ["IPTVMonitorCore"]),
        .testTarget(name: "IPTVMonitorUITests", dependencies: ["IPTVMonitorUI", "IPTVMonitorCore"]),
    ]
)
