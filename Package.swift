// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Spaces",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Spaces", targets: ["Spaces"]),
        .executable(name: "spacesctl", targets: ["spacesctl"]),
    ],
    dependencies: [],
    targets: [
        // Pure logic: models, layout math, fuzzy search, identity re-keying, time aggregation, CSV, IPC protocol.
        .target(name: "SpacesCore", path: "Sources/SpacesCore"),
        // Vendored MIT code: synthetic Dock-swipe gesture (jurplel/InstantSpaceSwitcher).
        .target(name: "DockSwipe", path: "Vendor/InstantSpaceSwitcher", exclude: ["LICENSE"], publicHeadersPath: "include"),
        .executableTarget(
            name: "Spaces",
            dependencies: ["SpacesCore", "DockSwipe"],
            path: "Sources/Spaces",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(name: "spacesctl", dependencies: ["SpacesCore"], path: "Sources/spacesctl"),
        // Independent ground-truth reader for integration tests (not shipped in the app bundle).
        .executableTarget(name: "spacesprobe", path: "Tests/Probe"),
        .testTarget(name: "UnitTests", dependencies: ["SpacesCore"], path: "Tests/Unit"),
    ]
)
