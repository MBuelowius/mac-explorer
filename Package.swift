// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Refiles",
    defaultLocalization: "en",
    platforms: [.macOS("26.0")],
    products: [.executable(name: "Refiles", targets: ["FilesApp"])],
    targets: [
        .systemLibrary(name: "CLibArchive", path: "src/CLibArchive"),
        .executableTarget(
            name: "FilesApp",
            dependencies: ["FilesAppControls", "FilesShared", "FilesStorage", "CLibArchive", "FilesLiveActivity"],
            path: "src/Files.App",
            resources: [.process("Strings"), .copy("Assets/FluentIcons/SidebarSections")]
        ),
        .target(name: "FilesLiveActivity", path: "src/Files.LiveActivity"),
        .target(name: "FilesAppControls", path: "src/Files.App.Controls"),
        .target(name: "FilesShared", path: "src/Files.Shared"),
        .target(name: "FilesStorage", dependencies: ["FilesFTP"], path: "src/Files.Storage"),
        .target(name: "FilesFTP", path: "src/Files.FTP", linkerSettings: [.linkedLibrary("curl")]),
        .testTarget(
            name: "FilesAppTests",
            dependencies: ["FilesApp"],
            path: "tests/Files.App.Tests"
        )
    ]
)
