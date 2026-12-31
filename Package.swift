// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CyberWatchKit",
    platforms: [.iOS(.v18), .watchOS(.v11), .macOS(.v15)],
    products: [
        .library(name: "CyberWatchKit", targets: ["CyberCore", "CyberDesign", "Survey", "Atlas", "SensorKit", "BluetoothAnalyzer", "WatchBridge", "Database"]),
        // Sous-ensemble pour la montre.
        .library(name: "CyberWatchRemote", targets: ["CyberCore", "CyberDesign", "WatchBridge", "Atlas", "SensorKit", "BluetoothAnalyzer", "Cymatics"]),
    ],
    targets: [
        .target(name: "CyberCore", path: "Packages/CyberCore"),
        .target(name: "CyberDesign", dependencies: ["CyberCore"], path: "Packages/CyberDesign"),
        // Plans et mesures : géométrie, précision et exports, sans caméra. Le scan lui-même vit dans l'app iPhone.
        .target(name: "Survey", path: "Packages/Survey"),
        .target(name: "Atlas", dependencies: ["CyberCore", "SensorKit"], path: "Packages/Atlas"),
        .target(name: "SensorKit", path: "Packages/SensorKit"),
        .target(name: "BluetoothAnalyzer", dependencies: ["CyberCore"], path: "Packages/BluetoothAnalyzer"),
        .target(name: "Cymatics", path: "Packages/Cymatics"),
        .target(name: "WatchBridge", dependencies: ["CyberCore"], path: "Packages/WatchBridge"),
        .target(name: "Database", path: "Packages/Database"),
        .testTarget(name: "UnitTests", dependencies: ["CyberCore", "Survey", "Atlas", "SensorKit", "BluetoothAnalyzer", "Cymatics", "WatchBridge", "Database"], path: "Tests/UnitTests"),
        .testTarget(name: "IntegrationTests", dependencies: ["CyberCore", "Atlas", "SensorKit"], path: "Tests/IntegrationTests"),
    ],
    swiftLanguageModes: [.v6]
)
