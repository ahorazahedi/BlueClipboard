// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "BlueClipboard",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "BlueClipboardCore"),
        .executableTarget(name: "BlueClipboard", dependencies: ["BlueClipboardCore"]),
        .testTarget(name: "BlueClipboardCoreTests", dependencies: ["BlueClipboardCore"]),
    ]
)
