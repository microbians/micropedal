// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "KawaiPedalApp",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "KawaiPedalApp", targets: ["KawaiPedalApp"])
    ],
    targets: [
        .executableTarget(
            name: "KawaiPedalApp",
            path: "Sources/KawaiPedalApp",
            linkerSettings: [
                .linkedFramework("CoreMIDI"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        )
    ]
)
