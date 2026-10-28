// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "openowl",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "openowl",
            path: "Sources/openowl"
        ),
        .testTarget(
            name: "openowlTests",
            dependencies: ["openowl"],
            path: "Tests/openowlTests"
        )
    ]
)
