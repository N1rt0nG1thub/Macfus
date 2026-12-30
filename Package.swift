// swift-tools-version:5.7
import PackageDescription

let package = Package(
    name: "Macfu",
    platforms: [
        .macOS(.v12)
    ],
    targets: [
        .executableTarget(
            name: "Macfu",
            path: "Sources/Macfu"
        )
    ]
)
