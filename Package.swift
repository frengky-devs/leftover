// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Leftover",
    platforms: [.macOS("26.0")],
    products: [
        .library(name: "LeftoverCore", targets: ["LeftoverCore"]),
        .executable(name: "leftover", targets: ["leftover"]),
        .executable(name: "LeftoverApp", targets: ["LeftoverApp"]),
    ],
    targets: [
        // Scanning, rules, explanations and file actions. No UI.
        .target(
            name: "LeftoverCore",
            resources: [.copy("Resources/known_apps.json")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Command-line tool: read-only scan to CSV or JSON.
        .executableTarget(
            name: "leftover",
            dependencies: ["LeftoverCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // SwiftUI Mac app.
        .executableTarget(
            name: "LeftoverApp",
            dependencies: ["LeftoverCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "LeftoverCoreTests",
            dependencies: ["LeftoverCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "LeftoverAppTests",
            dependencies: ["LeftoverApp", "LeftoverCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
