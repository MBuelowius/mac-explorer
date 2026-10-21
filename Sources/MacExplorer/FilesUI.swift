import AppKit

// Hand-ported from Files Community Toolbar.xaml, LayoutPage.xaml and HashesPage.xaml
// at 37506839c60b405b5d6c4966052666842121bca9 (MIT). See bundled XAML provenance.
enum FilesUI {
    enum HashAlgorithm: String, CaseIterable, Sendable {
        case crc32, md5, sha1, sha256, sha384, sha512

        var id: String { rawValue }
        var title: String { rawValue.uppercased() }
        var digestLength: Int {
            switch self {
            case .crc32: 8
            case .md5: 32
            case .sha1: 40
            case .sha256: 64
            case .sha384: 96
            case .sha512: 128
            }
        }
    }

    // Gallery is a macOS extension; upstream Adaptive is a preference, not a layout.
    @MainActor static let layoutChoices: [LayoutPicker.Choice] = [
        .init(id: "details", title: "Details", symbol: "list.bullet.rectangle"),
        .init(id: "list", title: "List", symbol: "list.bullet"),
        .init(id: "tiles", title: "Tiles", symbol: "rectangle.grid.1x2"),
        .init(id: "icons", title: "Icons", symbol: "square.grid.2x2"),
        .init(id: "columns", title: "Columns", symbol: "rectangle.split.3x1"),
        .init(id: "gallery", title: "Gallery", symbol: "photo.on.rectangle")
    ]

    static let algorithms = HashAlgorithm.allCases
}
