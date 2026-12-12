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
            dependencies: ["FilesAppControls", "FilesShared", "FilesStorage"],
            path: "src/Files.App",
            resources: [.process("Strings"), .copy("Assets/FluentIcons/SidebarSections")]
        ),
        .target(name: "FilesAppControls", path: "src/Files.App.Controls"),
        .target(name: "FilesShared", path: "src/Files.Shared"),
        .target(name: "FilesStorage", path: "src/Files.Storage"),
        .testTarget(
            name: "FilesAppTests",
            dependencies: ["FilesApp"],
            path: "tests/Files.App.Tests"
        )
    ]
)
