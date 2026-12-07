// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacCommander",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "MacCommander", targets: ["MacCommander"])],
    dependencies: [.package(url: "https://github.com/migueldeicaza/SwiftTerm.git", exact: "1.19.0")],
    targets: [
        .systemLibrary(name: "CArchive"),
        .target(name: "CommanderCore", dependencies: ["CArchive"]),
        .executableTarget(name: "MacCommander", dependencies: ["CommanderCore", .product(name: "SwiftTerm", package: "SwiftTerm")]),
        .testTarget(name: "CommanderCoreTests", dependencies: ["CommanderCore"]),
        .testTarget(name: "MacCommanderTests", dependencies: ["MacCommander"])
    ]
)
