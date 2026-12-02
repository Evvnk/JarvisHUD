// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "JarvisHUD",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "JarvisHUD", path: "Sources/JarvisHUD")
    ]
)
