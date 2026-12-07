// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SlimClip",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "SlimClip", targets: ["SlimClip"])
    ],
    targets: [
        .executableTarget(
            name: "SlimClip",
            path: "Sources/SlimClip",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
