// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Snip",
    platforms: [.macOS("26.0")],
    targets: [
        .executableTarget(
            name: "Snip",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
