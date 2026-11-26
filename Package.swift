// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "IPTVMonitor",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "IPTVMonitorCore"),
        .executableTarget(name: "IPTVMonitor", dependencies: ["IPTVMonitorCore"]),
        .testTarget(name: "IPTVMonitorCoreTests", dependencies: ["IPTVMonitorCore"]),
    ]
)
