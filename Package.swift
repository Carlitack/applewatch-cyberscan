// swift-tools-version: 6.2
import PackageDescription

// CryptoKit est utilisé sur les plateformes Apple ; swift-crypto (même API) sert
// uniquement à compiler et tester les moteurs sous Linux.
let linuxCrypto: Target.Dependency = .product(
    name: "Crypto", package: "swift-crypto", condition: .when(platforms: [.linux]))

let package = Package(
    name: "CyberWatchKit",
    platforms: [.iOS(.v18), .watchOS(.v11), .macOS(.v15)],
    products: [
        // Tout ce dont l'app iPhone a besoin.
        .library(name: "CyberWatchKit", targets: [
            "CyberCore", "NetworkScanner", "BluetoothAnalyzer", "WiFiAnalyzer", "OSINT",
            "VulnerabilityMonitor", "SSHManager", "PentestManager", "SecurityEngine",
            "WatchBridge", "Database", "CryptoSecurity", "CyberDesign", "ServiceAudit", "AppAudit", "CaptureAnalyzer", "SensorKit", "Atlas", "Survey",
            "LabCore", "LabClient", "LabEngine", "LabLink", "LabScreens",
        ]),
        // Sous-ensemble pour la montre : moteurs qui se contentent de HTTPS et du Bluetooth, aucun secret.
        .library(name: "CyberWatchRemote", targets: ["CyberCore", "WatchBridge", "CyberDesign", "BluetoothAnalyzer", "OSINT", "VulnerabilityMonitor", "SensorKit", "Atlas", "Cymatics", "LabCore", "LabLink"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.81.0"),
        .package(url: "https://github.com/apple/swift-nio-ssh.git", from: "0.15.5"),
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0"..<"6.0.0"),
    ],
    targets: [
        .target(name: "CyberCore", path: "Packages/CyberCore"),
        .target(name: "CyberDesign", dependencies: ["CyberCore"], path: "Packages/CyberDesign"),
        .target(name: "CryptoSecurity", dependencies: ["CyberCore", linuxCrypto], path: "Packages/CryptoSecurity"),
        .target(name: "NetworkScanner", dependencies: ["CyberCore"], path: "Packages/NetworkScanner"),
        .target(name: "CResolver", path: "Packages/CResolver",
                linkerSettings: [.linkedLibrary("resolv", .when(platforms: [.iOS, .macOS]))]),
        .target(name: "WiFiAnalyzer", dependencies: ["CyberCore", "NetworkScanner", "CResolver"], path: "Packages/WiFiAnalyzer"),
        .target(name: "BluetoothAnalyzer", dependencies: ["CyberCore"], path: "Packages/BluetoothAnalyzer"),
        .target(name: "OSINT", dependencies: ["CyberCore", linuxCrypto], path: "Packages/OSINT"),
        .target(name: "VulnerabilityMonitor", dependencies: ["CyberCore"], path: "Packages/VulnerabilityMonitor"),
        .target(name: "SSHManager", dependencies: [
            "CyberCore",
            .product(name: "NIOSSH", package: "swift-nio-ssh"),
            .product(name: "NIOCore", package: "swift-nio"),
            .product(name: "NIOPosix", package: "swift-nio"),
            .product(name: "Crypto", package: "swift-crypto"),
        ], path: "Packages/SSHManager"),
        .target(name: "PentestManager", dependencies: ["CyberCore"], path: "Packages/PentestManager",
                resources: [.process("Resources")]),
        .target(name: "AppAudit", dependencies: ["CyberCore", "PentestManager"], path: "Packages/AppAudit"),
        .target(name: "CaptureAnalyzer", dependencies: ["CyberCore", "PentestManager"], path: "Packages/CaptureAnalyzer"),
        .target(name: "ServiceAudit", dependencies: ["CyberCore", "OSINT", "PentestManager"], path: "Packages/ServiceAudit"),
        .target(name: "SecurityEngine", dependencies: ["CyberCore"], path: "Packages/SecurityEngine"),
        .target(name: "SensorKit", path: "Packages/SensorKit"),
        // Plans et mesures : géométrie et exports, sans caméra. Le scan lui-même vit dans l'app iPhone.
        .target(name: "Survey", path: "Packages/Survey"),
        .target(name: "Cymatics", path: "Packages/Cymatics"),
        .target(name: "Atlas", dependencies: ["CyberCore", "SensorKit"], path: "Packages/Atlas"),
        .target(name: "WatchBridge", dependencies: ["CyberCore"], path: "Packages/WatchBridge"),
        .target(name: "Database", dependencies: ["CyberCore", "CryptoSecurity", "NetworkScanner", "OSINT", "SSHManager", "SecurityEngine", "VulnerabilityMonitor"], path: "Packages/Database"),
        // Labo : client du serveur personnel (dépôt privé cyberwatch-x). `Models.swift` et `French.swift` y sont générés depuis son contrat.
        .target(name: "LabCore", path: "Packages/Lab/LabCore"),
        .target(name: "LabClient", dependencies: ["LabCore"], path: "Packages/Lab/LabClient"),
        .target(name: "LabEngine", dependencies: ["LabClient"], path: "Packages/Lab/LabEngine"),
        .target(name: "LabLink", dependencies: ["LabCore", "BluetoothAnalyzer", "CyberCore", "WatchBridge"], path: "Packages/Lab/LabLink"),
        .target(name: "LabScreens", dependencies: ["LabEngine", "LabLink", "CyberDesign"], path: "Packages/Lab/LabScreens", swiftSettings: [.defaultIsolation(MainActor.self)]),
        .target(name: "LabTestServer", dependencies: ["LabClient"], path: "Tests/LabTestServer"),
        .testTarget(name: "LabTests", dependencies: ["LabCore", "LabClient", "LabEngine", "LabLink", "LabTestServer", "BluetoothAnalyzer", "WatchBridge"], path: "Tests/LabTests", exclude: ["cases.json"]),
        .testTarget(name: "UnitTests", dependencies: [
            "CyberCore", "NetworkScanner", "BluetoothAnalyzer", "WiFiAnalyzer", "OSINT",
            "VulnerabilityMonitor", "SSHManager", "PentestManager", "SecurityEngine",
            "WatchBridge", "Database", "CryptoSecurity", "ServiceAudit", "AppAudit", "CaptureAnalyzer", "SensorKit", "Atlas", "Cymatics", "Survey",
        ], path: "Tests/UnitTests"),
        .testTarget(name: "IntegrationTests", dependencies: [
            "CyberCore", "NetworkScanner", "WiFiAnalyzer", "OSINT", "VulnerabilityMonitor", "SSHManager", "ServiceAudit", "Atlas", "SensorKit",
        ], path: "Tests/IntegrationTests"),
        .testTarget(name: "SecurityTests", dependencies: [
            "CyberCore", "NetworkScanner", "SSHManager", "CryptoSecurity", "WatchBridge", "Database",
        ], path: "Tests/SecurityTests"),
    ],
    swiftLanguageModes: [.v6]
)
