// swift-tools-version:6.2
//
// SwiftTerm spike for the native iOS mirror (REQ-010). Not part of the openOwl
// app target. Ghostty is the reference: `GhosttyVt` is the fork's libghostty-vt
// (same terminal code as the app), linked through the repo's
// ghostty-vt.xcframework symlink.
//
//   swift run spike width [devWidths.json]   SwiftTerm vs Ghostty column widths
//   swift run spike seed <pane> <cols> <rows> snapshot from the dev app -> both
//   swift run spike stream <bytes> <cols> <rows> [split...]  seed + raw bytes
//   swift run mirror-view <pane>             AppKit TerminalView on the dev socket
import PackageDescription

let package = Package(
    name: "swiftterm-mirror",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", exact: "1.99.4")
    ],
    targets: [
        .binaryTarget(name: "GhosttyVt", path: "ghostty-vt.xcframework"),
        .target(
            name: "SpikeKit",
            dependencies: [.product(name: "SwiftTerm", package: "SwiftTerm"), "GhosttyVt"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "spike",
            dependencies: ["SpikeKit"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "mirror-view",
            dependencies: ["SpikeKit", .product(name: "SwiftTerm", package: "SwiftTerm")],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
