import AppKit
import ExplorerCore

// Native adaptation of Files 37506839c60b405b5d6c4966052666842121bca9,
// DetailsLayoutPage.xaml:1110-1175 (Files Community, MIT). Finder colors replace
// database colors; activation uses an owner-captured native indexed folder scope.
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
    let actionWidth: CGFloat
    let chipWidths: [CGFloat]

    init(tags: [FileTag], font: NSFont, rowHeight: CGFloat) {
        self.tags = tags
        self.rowHeight = rowHeight
        let height = min(24, max(0, rowHeight - 2))
        self.height = height
        let glyphSize = min(16, max(0, height - 4))
        self.glyphSize = glyphSize
        actionWidth = min(20, height)
        let fittedFont = NSFontManager.shared.convert(font, toSize: min(font.pointSize, max(1, height - 4)))
        self.font = fittedFont
        chipWidths = tags.map {
            let label = NSTextFieldCell(textCell: $0.name)
            label.font = fittedFont
            label.lineBreakMode = .byTruncatingTail
            let name = min(Self.maximumNameWidth, ceil(label.cellSize.width))
            return Self.padding * 2 + glyphSize + Self.iconGap + name + Self.chipGap + min(20, height)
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
private final class DetailsTagRemoveButton: NSButton {
    var canRemove: () -> Bool = { false }
    var remove: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        title = ""
        image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        isBordered = false
        setButtonType(.momentaryPushIn)
        focusRingType = .exterior
        target = self
        action = #selector(removeTag(_:))
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var acceptsFirstResponder: Bool { isEnabled && !isHidden && canRemove() }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, !isHidden, canRemove() else { return false }
        return sendAction(action, to: target)
    }
    @objc private func removeTag(_ sender: Any?) {
        guard isEnabled, !isHidden, canRemove() else { return }
        remove?()
    }
    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { superview?.mouseDown(with: event) }
        else { super.mouseDown(with: event) }
    }
    override func menu(for event: NSEvent) -> NSMenu? { superview?.menu(for: event) }
    override func rightMouseDown(with event: NSEvent) { superview?.rightMouseDown(with: event) }
}

@MainActor
private final class DetailsTagChip: NSButton {
    let glyph = DetailsGlyphImageView()
    let removeButton = DetailsTagRemoveButton(frame: .zero)
    let label: NSTextField
    let fileTag: FileTag
    let geometry: DetailsTagLayout
    var activate: (() -> Void)?
    var emphasized = false {
        didSet { updateColors() }
    }

    init(tag: FileTag, geometry: DetailsTagLayout) {
        self.fileTag = tag
        self.geometry = geometry
        label = NSTextField(labelWithString: tag.name)
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setButtonType(.momentaryPushIn)
        focusRingType = .exterior
        target = self
        action = #selector(activateTag)
        toolTip = "Find tag “\(tag.name)” in the indexed folder/subfolders"
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Find tag “\(tag.name)” in this folder and subfolders")
        setAccessibilityHelp(toolTip)
        glyph.image = NSImage(systemSymbolName: "tag.fill", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: geometry.glyphSize, weight: .regular))
        glyph.imageScaling = .scaleProportionallyUpOrDown
        glyph.toolTip = toolTip
        glyph.setAccessibilityElement(false)
        label.font = geometry.font
        label.lineBreakMode = .byTruncatingTail
        label.maximumNumberOfLines = 1
        label.toolTip = toolTip
        label.setAccessibilityElement(false)
        addSubview(glyph)
        addSubview(label)
        // Always visible: keyboard users get the same compact action without a hover prerequisite.
        addSubview(removeButton)
        setAccessibilityChildren([removeButton])
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override var wantsDefaultClipping: Bool { true }
    override var acceptsFirstResponder: Bool { isEnabled }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit === removeButton || hit.isDescendant(of: removeButton) { return removeButton }
        return self
    }
    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, !isHidden else { return false }
        return sendAction(#selector(activateTag(_:)), to: self)
    }

    @objc private func activateTag(_ sender: Any?) { activate?() }

    private var table: NSTableView? {
        var ancestor = superview
        while let view = ancestor {
            if let table = view as? NSTableView { return table }
            ancestor = view.superview
        }
        return nil
    }

    override func mouseDown(with event: NSEvent) {
        if event.modifierFlags.contains(.control) { table?.mouseDown(with: event) }
        else { super.mouseDown(with: event) }
    }
    override func menu(for event: NSEvent) -> NSMenu? { table?.menu(for: event) }
    override func rightMouseDown(with event: NSEvent) { table?.rightMouseDown(with: event) }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }

    private func updateColors() {
        label.textColor = emphasized ? .alternateSelectedControlTextColor : .labelColor
        removeButton.contentTintColor = emphasized ? .alternateSelectedControlTextColor : .secondaryLabelColor
        glyph.contentTintColor = emphasized ? .alternateSelectedControlTextColor : DetailsTagLayout.color(fileTag.color)
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        let padding = min(DetailsTagLayout.padding, bounds.width / 2)
        let size = min(geometry.glyphSize, max(0, bounds.width - padding * 2), bounds.height)
        glyph.frame = NSRect(x: padding, y: (bounds.height - size) / 2, width: size, height: size)
        let x = min(bounds.width, glyph.frame.maxX + DetailsTagLayout.iconGap)
        let actionWidth = min(geometry.actionWidth, max(0, bounds.width - padding * 2))
        let actionHeight = min(geometry.height, bounds.height)
        removeButton.frame = NSRect(x: max(0, bounds.width - padding - actionWidth),
                                    y: (bounds.height - actionHeight) / 2,
                                    width: actionWidth, height: actionHeight)
        removeButton.isHidden = actionWidth < geometry.actionWidth || bounds.width < x + actionWidth + DetailsTagLayout.chipGap + padding
        let labelHeight = min(bounds.height, ceil(label.cell?.cellSize.height ?? bounds.height))
        label.frame = NSRect(x: x, y: (bounds.height - labelHeight) / 2,
                             width: min(DetailsTagLayout.maximumNameWidth, max(0, removeButton.frame.minX - DetailsTagLayout.chipGap - x)), height: labelHeight)
    }

    override func draw(_ dirtyRect: NSRect) {
        (emphasized ? NSColor.alternateSelectedControlTextColor.withAlphaComponent(0.14) : NSColor.quaternaryLabelColor).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: bounds.height / 2, yRadius: bounds.height / 2).fill()
    }
}

@MainActor
final class DetailsTagCell: NSTableCellView {
    private(set) var geometry: DetailsTagLayout?
    private var activation: ((FileTag) -> Void)?
    private var binding = UUID()
    private var removal: ((FileTag, @escaping @MainActor () -> Bool) -> Void)?
    private var removalFileName = ""

    func bindRemoval(fileName: String, _ removal: @escaping (FileTag, @escaping @MainActor () -> Bool) -> Void) {
        removalFileName = fileName
        self.removal = removal
        for chip in subviews.compactMap({ $0 as? DetailsTagChip }) { configureRemoval(chip) }
    }

    private func configureRemoval(_ chip: DetailsTagChip) {
        let binding = binding
        let current: @MainActor () -> Bool = { [weak self, weak chip] in
            guard let self, let chip else { return false }
            return self.binding == binding && self.removal != nil && chip.superview === self &&
                self.superview != nil && !self.isHiddenOrHasHiddenAncestor && !chip.isHidden &&
                !chip.removeButton.isHidden && chip.removeButton.isEnabled && !chip.fileTag.name.isEmpty
        }
        chip.removeButton.isEnabled = removal != nil && !chip.fileTag.name.isEmpty
        chip.removeButton.toolTip = "Remove tag “\(chip.fileTag.name)” from “\(removalFileName)”"
        chip.removeButton.setAccessibilityLabel(chip.removeButton.toolTip)
        chip.removeButton.canRemove = current
        chip.removeButton.remove = { [weak self, weak chip] in
            guard let chip else { return }
            self?.removal?(chip.fileTag, current)
        }
    }

    func bindActivation(_ activation: @escaping (FileTag) -> Void) {
        self.activation = activation
        for chip in subviews.compactMap({ $0 as? DetailsTagChip }) { chip.isEnabled = !chip.fileTag.name.isEmpty }
    }

    override var wantsDefaultClipping: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            for chip in subviews.compactMap({ $0 as? DetailsTagChip }) {
                chip.emphasized = backgroundStyle == .emphasized
            }
        }
    }

    func configure(tags: [FileTag], font: NSFont, rowHeight: CGFloat) {
        if geometry?.tags != tags { activation = nil; removal = nil }
        binding = UUID()
        let binding = binding
        for child in subviews { child.removeFromSuperview() }
        imageView = nil
        textField = nil
        let geometry = DetailsTagLayout(tags: tags, font: font, rowHeight: rowHeight)
        self.geometry = geometry
        let value = tags.isEmpty ? nil : tags.map(\.name).joined(separator: ", ")
        toolTip = value
        setAccessibilityElement(false)
        setAccessibilityRole(.group)
        setAccessibilityLabel(value == nil ? nil : "Tags")
        setAccessibilityValue(value)
        setAccessibilityHelp(value)
        for tag in tags {
            let chip = DetailsTagChip(tag: tag, geometry: geometry)
            chip.isEnabled = activation != nil && !tag.name.isEmpty
            chip.activate = { [weak self, weak chip] in
                guard let self, let chip, self.binding == binding,
                      chip.superview === self, self.superview != nil, !chip.isHidden else { return }
                self.activation?(tag)
            }
            configureRemoval(chip)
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
