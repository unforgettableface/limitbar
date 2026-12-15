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
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "LimitBarKit", targets: ["LimitBarKit"]),
        .library(name: "RoomiesUI", targets: ["RoomiesUI"]),
        // CloudKit transport. Only for the team-signed companion targets (Companion/): never linked into the
        // ad-hoc signed menu bar app, which has no iCloud entitlement.
        .library(name: "LimitBarCloud", targets: ["LimitBarCloud"]),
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
        .target(name: "RoomiesUI", dependencies: ["LimitBarKit"]),
        .executableTarget(
            name: "LimitBar",
            dependencies: ["LimitBarKit", "RoomiesUI"],
            path: "Sources/LimitBar",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "LimitBarKitTests",
            dependencies: ["LimitBarKit"],
            path: "tests/LimitBarKitTests"
        ),
    ]
)
