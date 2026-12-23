// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Notchy",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "Notchy", path: "Sources/Notchy")
    ]
)
