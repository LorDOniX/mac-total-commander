// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacCommander",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MacCommander", targets: ["MacCommander"])],
    targets: [
        .target(name: "CommanderCore"),
        .executableTarget(name: "MacCommander", dependencies: ["CommanderCore"]),
        .testTarget(name: "CommanderCoreTests", dependencies: ["CommanderCore"]),
        .testTarget(name: "MacCommanderTests", dependencies: ["MacCommander"])
    ]
)
