// swift-tools-version: 6.4
import PackageDescription

let settings: [SwiftSetting] = [.enableUpcomingFeature("NonisolatedNonsendingByDefault")]

let package = Package(
    name: "LookseeCore",
    platforms: [.macOS("27.0")],
    products: [.library(name: "LookseeCore", targets: ["LookseeCore"])],
    targets: [
        .target(name: "LookseeCore", swiftSettings: settings, linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "looksee-cli", dependencies: ["LookseeCore"], swiftSettings: settings),
        .testTarget(name: "LookseeCoreTests", dependencies: ["LookseeCore"], swiftSettings: settings),
    ]
)
