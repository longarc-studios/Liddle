// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LidSession",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "LidSession", targets: ["LidSession"])],
    targets: [
        .target(name: "SessionCore"),
        .executableTarget(name: "LidSession", dependencies: ["SessionCore"]),
        .testTarget(name: "SessionCoreTests", dependencies: ["SessionCore"]),
    ],
    swiftLanguageModes: [.v5]
)
