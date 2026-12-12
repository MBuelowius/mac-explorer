// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "MacExplorer",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "MacExplorer", targets: ["FilesApp"])],
    targets: [
        .executableTarget(
            name: "FilesApp",
            dependencies: ["FilesAppControls"],
            path: "src/Files.App",
            resources: [.process("Strings")]
        ),
        .target(name: "FilesAppControls", path: "src/Files.App.Controls"),
        .testTarget(
            name: "FilesAppTests",
            dependencies: ["FilesApp"],
            path: "tests/Files.App.Tests"
        )
    ]
)
