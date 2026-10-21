import AppKit

struct FolderAppearance: Codable {
    var imagePath: String?
    var red: Double = 1
    var green: Double = 1
    var blue: Double = 1
    var opacity: Double = 0.35

    private static let key = "folderBackgrounds"

    static func load(folder: URL?, defaults: UserDefaults = .standard) -> FolderAppearance? {
        guard let folder, let data = defaults.dictionary(forKey: key)?[folder.standardizedFileURL.path] as? Data else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    static func save(_ appearance: FolderAppearance?, folder: URL, defaults: UserDefaults = .standard) {
        var saved = defaults.dictionary(forKey: key) ?? [:]
        saved[folder.standardizedFileURL.path] = appearance.flatMap { try? JSONEncoder().encode($0) }
        defaults.set(saved, forKey: key)
    }

    @MainActor var color: NSColor { NSColor(srgbRed: red, green: green, blue: blue, alpha: 1) }

    @MainActor static func apply(to browser: FileBrowser, folder: URL?, defaults: UserDefaults = .standard) {
        let appearance = load(folder: folder, defaults: defaults)
        let image = appearance?.imagePath.flatMap { NSImage(contentsOfFile: $0) }
        func visit(_ view: NSView) {
            // Only file surfaces are transparent; previews and controls retain their native backgrounds.
            if let scroll = view as? NSScrollView,
               scroll.documentView is NSTableView || scroll.documentView is NSCollectionView {
                let existing = scroll.subviews.compactMap { $0 as? FolderBackgroundView }.first
                if let appearance {
                    let background = existing ?? FolderBackgroundView(frame: scroll.bounds)
                    if existing == nil {
                        background.autoresizingMask = [.width, .height]
                        scroll.addSubview(background, positioned: .below, relativeTo: scroll.contentView)
                    }
                    background.appearanceValue = appearance
                    background.image = image
                    background.needsDisplay = true
                    scroll.drawsBackground = false
                    scroll.contentView.drawsBackground = false
                    (scroll.documentView as? NSTableView)?.backgroundColor = .clear
                    (scroll.documentView as? NSCollectionView)?.backgroundColors = [.clear]
                } else if let existing {
                    scroll.drawsBackground = existing.scrollDrawsBackground
                    scroll.contentView.drawsBackground = existing.clipDrawsBackground
                    (scroll.documentView as? NSTableView)?.backgroundColor = existing.tableColor
                    (scroll.documentView as? NSCollectionView)?.backgroundColors = existing.collectionColors
                    existing.removeFromSuperview()
                }
            }
            for child in view.subviews where !(child is FolderBackgroundView) { visit(child) }
        }
        visit(browser.view)
    }
}

@MainActor
private final class FolderBackgroundView: NSView {
    var appearanceValue = FolderAppearance()
    var image: NSImage?
    var scrollDrawsBackground = true
    var clipDrawsBackground = true
    var tableColor = NSColor.textBackgroundColor
    var collectionColors = [NSColor.textBackgroundColor]

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        guard let scroll = superview as? NSScrollView else { return }
        scrollDrawsBackground = scroll.drawsBackground
        clipDrawsBackground = scroll.contentView.drawsBackground
        tableColor = (scroll.documentView as? NSTableView)?.backgroundColor ?? .textBackgroundColor
        collectionColors = (scroll.documentView as? NSCollectionView)?.backgroundColors ?? [.textBackgroundColor]
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        let opacity = min(1, max(0, appearanceValue.opacity))
        if let image {
            image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: opacity,
                       respectFlipped: true, hints: nil)
        } else if appearanceValue.imagePath == nil {
            appearanceValue.color.withAlphaComponent(opacity).setFill()
            bounds.fill(using: .sourceOver)
        }
    }
}
