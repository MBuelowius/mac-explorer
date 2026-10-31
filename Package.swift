// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MacExplorer",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "MacExplorer", targets: ["MacExplorer"])],
    targets: [
        .target(name: "ExplorerCore", linkerSettings: [.linkedLibrary("iconv")]),
        .executableTarget(name: "MacExplorer", dependencies: ["ExplorerCore"]),
        .testTarget(name: "ExplorerCoreTests", dependencies: ["ExplorerCore"]),
        .testTarget(name: "MacExplorerTests", dependencies: ["MacExplorer"])
    ]
)
