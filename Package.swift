// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DuoCommander",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure file-system logic. No UI, no AppKit — so it can be unit tested.
        .target(
            name: "DuoCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The SwiftUI / AppKit application.
        .executableTarget(
            name: "DuoCommander",
            dependencies: ["DuoCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "DuoCoreTests",
            dependencies: ["DuoCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
