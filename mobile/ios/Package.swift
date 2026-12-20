// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "GlowPondCompanion",
    platforms: [
        .iOS(.v16),
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "GlowPondCore",
            targets: ["GlowPondCore"]
        ),
        .library(
            name: "GlowPondApp",
            targets: ["GlowPondApp"]
        )
    ],
    targets: [
        .target(
            name: "GlowPondCore",
            path: "Sources/GlowPondCore"
        ),
        .target(
            name: "GlowPondApp",
            dependencies: ["GlowPondCore"],
            path: "Sources/GlowPondApp"
        ),
        .testTarget(
            name: "GlowPondCoreTests",
            dependencies: ["GlowPondCore"],
            path: "Tests/GlowPondCoreTests"
        )
    ]
)
