import AppKit
import ExplorerCore

// Native adaptation of Files 37506839c60b405b5d6c4966052666842121bca9,
// DetailsLayoutPage.xaml:1110-1175 (Files Community, MIT). Finder colors replace
// database colors; row-constrained chips remain passive native metadata.
@MainActor
struct DetailsTagLayout {
    static let inset: CGFloat = 8
    static let padding: CGFloat = 8
    static let iconGap: CGFloat = 8
    static let chipGap: CGFloat = 4
    static let maximumNameWidth: CGFloat = 200

    let tags: [FileTag]
    let font: NSFont
    let rowHeight: CGFloat
    let height: CGFloat
    let glyphSize: CGFloat
    let chipWidths: [CGFloat]

    init(tags: [FileTag], font: NSFont, rowHeight: CGFloat) {
        self.tags = tags
        self.rowHeight = rowHeight
        let height = min(24, max(0, rowHeight - 2))
        self.height = height
        let glyphSize = min(16, max(0, height - 4))
        self.glyphSize = glyphSize
        let fittedFont = NSFontManager.shared.convert(font, toSize: min(font.pointSize, max(1, height - 4)))
        self.font = fittedFont
        chipWidths = tags.map {
            let label = NSTextFieldCell(textCell: $0.name)
            label.font = fittedFont
            label.lineBreakMode = .byTruncatingTail
            let name = min(Self.maximumNameWidth, ceil(label.cellSize.width))
            return Self.padding * 2 + glyphSize + Self.iconGap + name
        }
    }

    var width: CGFloat {
        Self.inset * 2 + chipWidths.reduce(0, +) + CGFloat(max(0, tags.count - 1)) * Self.chipGap
    }

    static func color(_ index: Int) -> NSColor {
        switch index {
        case 1: .systemGray
        case 2: .systemGreen
        case 3: .systemPurple
        case 4: .systemBlue
        case 5: .systemYellow
        case 6: .systemRed
        case 7: .systemOrange
        default: .secondaryLabelColor
        }
    }
}

@MainActor
private final class DetailsTagChip: NSView {
    let glyph = DetailsGlyphImageView()
    let label: NSTextField
    let fileTag: FileTag
    let geometry: DetailsTagLayout
    var emphasized = false {
        didSet { updateColors() }
    }

    init(tag: FileTag, geometry: DetailsTagLayout) {
        self.fileTag = tag
        self.geometry = geometry
        label = NSTextField(labelWithString: tag.name)
        super.init(frame: .zero)
        toolTip = tag.name
        setAccessibilityElement(false)
        glyph.image = NSImage(systemSymbolName: "tag.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: geometry.glyphSize, weight: .regular))
        glyph.imageScaling = .scaleProportionallyUpOrDown
        glyph.toolTip = tag.name
        glyph.setAccessibilityElement(false)
        label.font = geometry.font
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.toolTip = tag.name
        label.setAccessibilityElement(false)
        addSubview(glyph)
        addSubview(label)
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var wantsDefaultClipping: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    private func updateColors() {
        label.textColor = emphasized ? .alternateSelectedControlTextColor : .labelColor
        glyph.contentTintColor = emphasized ? .alternateSelectedControlTextColor : DetailsTagLayout.color(fileTag.color)
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let padding = min(DetailsTagLayout.padding, bounds.width / 2)
        let size = min(geometry.glyphSize, max(0, bounds.width - padding * 2), bounds.height)
        glyph.frame = NSRect(x: padding, y: (bounds.height - size) / 2, width: size, height: size)
        let x = min(bounds.width, glyph.frame.maxX + DetailsTagLayout.iconGap)
        let labelHeight = min(bounds.height, ceil(label.cell?.cellSize.height ?? bounds.height))
        label.frame = NSRect(x: x, y: (bounds.height - labelHeight) / 2,
                             width: min(DetailsTagLayout.maximumNameWidth, max(0, bounds.width - x - padding)), height: labelHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        (emphasized ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.14) : NSColor.quaternaryLabelColor).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }
}

@MainActor
final class DetailsTagCell: NSTableCellView {
    private(set) var geometry: DetailsTagLayout?

    override var wantsDefaultClipping: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            for chip in subviews.compactMap({ $0 as? DetailsTagChip }) {
                chip.emphasized = backgroundStyle == .emphasized
            }
        }
    }

    func configure(tags: [FileTag], font: NSFont, rowHeight: CGFloat) {
        for child in subviews { child.removeFromSuperview() }
        imageView = nil
        textField = nil
        let geometry = DetailsTagLayout(tags: tags, font: font, rowHeight: rowHeight)
        self.geometry = geometry
        let value = tags.isEmpty ? nil : tags.map(\.name).joined(separator: ", ")
        toolTip = value
        setAccessibilityElement(value != nil)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(value == nil ? nil : "Tags")
        setAccessibilityValue(value)
        setAccessibilityHelp(value)
        for tag in tags {
            let chip = DetailsTagChip(tag: tag, geometry: geometry)
            chip.emphasized = backgroundStyle == .emphasized
            addSubview(chip)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let geometry else { return }
        var x = min(DetailsTagLayout.inset, bounds.width)
        let end = max(x, bounds.width - DetailsTagLayout.inset)
        for (chip, width) in zip(subviews, geometry.chipWidths) {
            let available = max(0, end - x)
            let fittedWidth = min(width, available)
            let height = min(geometry.height, bounds.height)
            chip.isHidden = fittedWidth == 0 || height == 0
            chip.frame = NSRect(x: min(x, end), y: (bounds.height - height) / 2, width: fittedWidth, height: height)
            chip.needsLayout = true
            x = min(end, x + fittedWidth + DetailsTagLayout.chipGap)
        }
    }
}
