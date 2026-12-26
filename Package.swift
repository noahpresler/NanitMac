// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "NanitMac",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "NanitMacCore", targets: ["NanitMacCore"]),
        .executable(name: "NanitMac", targets: ["NanitMac"]),
    ],
    targets: [
        .target(
            name: "NanitMacCore",
            path: "Sources/NanitMacCore"
        ),
        .executableTarget(
            name: "NanitMac",
            dependencies: ["NanitMacCore"],
            path: "Sources/NanitMac",
            resources: [
                .copy("Resources/Fonts"),
                .copy("Resources/player.html"),
            ]
        ),
        .testTarget(
            name: "NanitMacCoreTests",
            dependencies: ["NanitMacCore"],
            path: "Tests/NanitMacCoreTests"
        ),
    ]
)
