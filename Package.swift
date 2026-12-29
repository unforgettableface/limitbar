// swift-tools-version:6.0
// LimitBar — a macOS menu bar app with the usage limits of your AI coding CLIs.
// Build the app: scripts/build-app.sh <out-dir>
//
// LimitBarKit is the portable part shared with the iPhone companion (Companion/): the versioned, normalized
// quota contract the Mac publishes, freshness rules, merging and the tracked-provider limits. It holds no
// provider acquisition code and nothing macOS-only.
import PackageDescription

let package = Package(
    name: "LimitBar",
    platforms: [.macOS(.v14), .iOS(.v17), .watchOS(.v10), .tvOS(.v17), .visionOS(.v1)],
    products: [
        .library(name: "LimitBarKit", targets: ["LimitBarKit"]),
        // CloudKit transport. Only for the team-signed companion targets (Companion/): never linked into the
        // ad-hoc signed menu bar app, which has no iCloud entitlement.
        .library(name: "LimitBarCloud", targets: ["LimitBarCloud"]),
        // Porter: universal challenge-driven authentication broker library & MCP/CLI binary.
        .library(name: "PorterKit", targets: ["PorterKit"]),
        .executable(name: "porter", targets: ["PorterCLI"]),
    ],
    targets: [
        .target(
            name: "LimitBarKit",
            path: "Sources/LimitBarKit"
        ),
        .target(
            name: "LimitBarCloud",
            dependencies: ["LimitBarKit"],
            path: "Sources/LimitBarCloud"
        ),
        .executableTarget(
            name: "LimitBar",
            dependencies: ["LimitBarKit"],
            path: "Sources/LimitBar",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "PorterKit",
            dependencies: ["LimitBarKit"],
            path: "Sources/PorterKit"
        ),
        .executableTarget(
            name: "PorterCLI",
            dependencies: ["PorterKit"],
            path: "Sources/PorterCLI"
        ),
        .testTarget(
            name: "LimitBarCollectorTests",
            dependencies: ["LimitBar", "LimitBarKit"],
            path: "tests/LimitBarCollectorTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "LimitBarCloudTests", dependencies: ["LimitBarCloud"], path: "tests/LimitBarCloudTests"),
        .testTarget(
            name: "LimitBarKitTests",
            dependencies: ["LimitBarKit"],
            path: "tests/LimitBarKitTests"
        ),
        .testTarget(
            name: "PorterKitTests",
            dependencies: ["PorterKit"],
            path: "tests/PorterKitTests"
        ),
    ]
)
