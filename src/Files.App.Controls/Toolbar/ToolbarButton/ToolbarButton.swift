// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

public class ToolbarButton: NSButton {
    public var label: String = "" {
        didSet {
            // macOS: AutomationProperties.Name -> the NSButton title, which AppKit reports as AXTitle; draw(_:) renders the visible text.
            title = label
            toolTip = label
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    public var themedIcon: String? { didSet { iconView.style = themedIcon; updateContents() } }
    public var iconImage: NSImage? { didSet { updateContents() } }
    public var iconSize: CGFloat = 16 { didSet { iconView.iconSize = iconSize; updateContents() } }
    public var showsLabel = true { didSet { updateContents() } }
    /// Tints the symbol with the accent colour without the checked fill, as the Omnibar's active mode does.
    public var isAccented = false { didSet { needsDisplay = true } }
    public var click: (() -> Void)?

    // macOS: Fluent ThemedIcon glyphs -> the SF Symbols AppKit toolbars use, where a symbol carries the same meaning.
    // Keys missing here keep upstream's ThemedIcon.
    public static let systemSymbolNames: [String: String] = [
        "NavBack": "chevron.backward", "NavForward": "chevron.forward", "NavUp": "arrow.up", "Refresh": "arrow.clockwise",
        "PanelLeft": "sidebar.left", "Shelf": "tray.2", "StatusCenter": "list.bullet.clipboard", "Git.Branch": "arrow.triangle.branch", "More": "ellipsis",
        "New.Item": "plus.circle", "New.Folder": "folder.badge.plus", "New.File": "doc.badge.plus",
        "Cut": "scissors", "Copy": "doc.on.doc", "Paste": "doc.on.clipboard", "Rename": "pencil",
        "Share": "square.and.arrow.up", "Delete": "trash", "Properties": "info.circle",
        "Filter": "line.3.horizontal.decrease", "Sorting": "arrow.up.arrow.down", "Grouping": "rectangle.3.group",
        "SelectMode": "checkmark.circle", "SelectAll": "checklist.checked", "SelectInvert": "checklist",
        "SelectNone": "checklist.unchecked",
        "IconLayout.Details": "list.bullet", "IconLayout.List": "list.dash", "IconLayout.Cards": "rectangle.grid.1x2",
        "IconLayout.Grid": "square.grid.2x2", "IconLayout.Columns": "rectangle.split.3x1",
        "Omnibar.Path": "folder", "Omnibar.Commands": "command", "Omnibar.Search": "magnifyingglass",
        "Properties.General": "doc.text", "Properties.Signatures": "signature", "Properties.Security": "lock.shield",
        "Properties.Hashes": "number", "Properties.Shortcut": "arrow.up.forward.square", "Properties.Info": "list.bullet.rectangle",
        "Properties.CustomizeFolder": "paintbrush",
        // Command and menu glyphs.
        "New.Window": "macwindow.badge.plus", "OpenFile": "arrow.up.right.square", "OpenWith": "arrow.up.forward.app",
        "OpenInTab": "plus.square.on.square", "OpenInWindow": "macwindow.badge.plus", "Folder": "folder",
        "CopyAsPath": "character.textbox", "Shortcut": "arrowshape.turn.up.right", "URL": "link",
        "FavoritePin": "pin", "FavoritePinRemove": "pin.slash", "TagEdit": "tag", "Zip": "archivebox",
        "RestoreDeleted": "arrow.uturn.backward", "Settings": "gearshape", "SetWallpaper.16": "photo",
        "ImageRotate.ACW": "rotate.left", "ImageRotate.CW": "rotate.right", "Actions.FontInstall": "textformat",
        "PanelRight": "sidebar.right", "PanelLeftClose": "xmark.rectangle",
        "Panes.Vertical": "rectangle.split.2x1", "Panes.Horizontal": "rectangle.split.1x2",
        "CompactOverlay": "pip.enter", "CompactOverlayExit": "pip.exit", "IconLayout.Auto": "aspectratio",
        "Git": "arrow.triangle.branch", "AppUpdatedBox": "newspaper", "Actions.Eject": "eject",
        // macOS: commands upstream draws from the Segoe Fluent Icons font, keyed by code point; the font is not on the Mac.
        "\u{E72B}": "chevron.backward", "\u{E72A}": "chevron.forward", "\u{E74A}": "arrow.up", "\u{E74B}": "arrow.down",
        "\u{E72C}": "arrow.clockwise", "\u{E80F}": "house", "\u{E768}": "play", "\u{E91B}": "photo",
        "\u{EB95}": "checkmark.seal", "\u{E71D}": "square.grid.2x2", "\u{E71B}": "link", "\u{E7C3}": "doc.badge.plus",
        "\u{E197}": "folder", "\u{E8B7}": "folder.badge.plus", "\u{E8DA}": "folder", "\u{E790}": "circle.lefthalf.filled",
        "\u{E756}": "terminal", "\u{E70F}": "square.and.pencil", "\u{EDAB}": "arrow.triangle.2.circlepath"
    ]

    public static func systemSymbolName(forThemedIcon key: String) -> String? {
        systemSymbolNames[key.hasPrefix("App.ThemedIcons.") ? String(key.dropFirst("App.ThemedIcons.".count)) : key]
    }

    // macOS: WinUI MenuFlyoutItem icons -> the SF Symbol as a template image, as macOS 26 menus show them;
    // the rasterised Fluent glyph stays for keys without a symbol.
    public static func menuImage(forThemedIcon key: String, appearance: NSAppearance) -> NSImage? {
        if let symbol = systemSymbolName(forThemedIcon: key) {
            return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        }
        let icon = ThemedIcon(style: key)
        icon.appearance = appearance
        return icon.makeImage()
    }

    override public var isEnabled: Bool {
        didSet {
            iconView.isEnabled = isEnabled
            updateTrailingTint()
            needsDisplay = true
        }
    }

    override public var state: NSControl.StateValue {
        didSet {
            updateContents()
        }
    }

    var content: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let content { addSubview(content) }
            updateContents()
        }
    }
    var minimumSize = NSSize(width: 32, height: 32) { didSet { invalidateIntrinsicContentSize() } }
    var contentInsets = NSEdgeInsets(top: 4, left: 4, bottom: 4, right: 4) {
        didSet { invalidateIntrinsicContentSize(); needsLayout = true }
    }
    public var cornerRadius: CGFloat = 4
    var leadingCornerRadius: CGFloat?
    var isToggleStyle = false
    var symbolName: String? { didSet { updateContents() } }
    var symbolPointSize: CGFloat = 12 { didSet { updateContents() } }
    var trailingSymbolName: String? { didSet { updateContents() } }

    let iconView = ThemedIcon()
    private let symbolView = NSImageView()
    private let trailingSymbolView = NSImageView()
    private var tracking: NSTrackingArea?
    private var pointerOver = false { didSet { needsDisplay = true } }
    private var textFrame = NSRect.zero
    private var usesMappedSymbol = false

    public init(label: String = "", themedIcon: String? = nil) {
        super.init(frame: .zero)
        isBordered = false
        // macOS: WinUI focus states -> AppKit's keyboard focus ring and button activation.
        focusRingType = .default
        font = .systemFont(ofSize: 14)
        target = self
        action = #selector(invoke(_:))
        setAccessibilityRole(.button)
        addSubview(iconView)
        for view in [symbolView, trailingSymbolView] {
            view.setAccessibilityElement(false)
            addSubview(view)
        }
        self.label = label
        self.themedIcon = themedIcon
        title = label
        toolTip = label
        iconView.style = themedIcon
        updateContents()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    @objc func invoke(_ sender: Any?) { click?() }

    private var visibleTitle: String { showsLabel && content == nil ? label : "" }
    private var titleWidth: CGFloat {
        ceil((visibleTitle as NSString).size(withAttributes: [.font: font ?? NSFont.systemFont(ofSize: 14)]).width)
    }
    private var contentWidth: CGFloat {
        if let content { return max(0, content.fittingSize.width, content.frame.width) }
        if usesMappedSymbol, let image = symbolView.image { return max(iconSize, ceil(image.size.width)) }
        return max(themedIcon == nil && iconImage == nil ? 0 : iconSize, symbolName == nil ? 0 : symbolPointSize)
    }
    private var trailingWidth: CGFloat { trailingSymbolName == nil ? 0 : 8 }
    private var entriesWidth: CGFloat {
        let widths = [contentWidth, titleWidth, trailingWidth].filter { $0 > 0 }
        return widths.reduce(0, +) + 4 * CGFloat(max(0, widths.count - 1))
    }

    public override var intrinsicContentSize: NSSize {
        .init(
            width: max(minimumSize.width, entriesWidth + contentInsets.left + contentInsets.right),
            height: minimumSize.height
        )
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    public override func acceptsFirstMouse(for event: NSEvent?) -> Bool { isEnabled }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
            owner: self, userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    public override func mouseEntered(with event: NSEvent) { pointerOver = true }
    public override func mouseExited(with event: NSEvent) { pointerOver = false }

    public override func highlight(_ flag: Bool) {
        super.highlight(flag)
        needsDisplay = true
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    public override func layout() {
        super.layout()
        let available = max(0, bounds.width - contentInsets.left - contentInsets.right)
        let actualWidth = min(entriesWidth, available)
        let gaps = max(0, entriesWidth - contentWidth - titleWidth - trailingWidth)
        let fullContentWidth = min(actualWidth, contentWidth)
        let fullTrailingWidth = min(trailingWidth, max(0, actualWidth - fullContentWidth))
        let actualTitleWidth = max(0, actualWidth - fullContentWidth - fullTrailingWidth - gaps)
        var x = contentInsets.left + max(0, (available - actualWidth) / 2)
        func frame(width: CGFloat, height: CGFloat) -> NSRect {
            NSRect(x: x, y: (bounds.height - height) / 2, width: width, height: height)
        }
        iconView.frame = frame(width: fullContentWidth, height: iconSize)
        let symbolHeight = usesMappedSymbol ? max(iconSize, symbolView.image?.size.height ?? 0) : iconImage == nil ? symbolPointSize : iconSize
        symbolView.frame = frame(width: fullContentWidth, height: symbolHeight)
        if let content {
            content.frame = frame(width: fullContentWidth, height: max(16, content.fittingSize.height))
        }
        if fullContentWidth > 0 { x += fullContentWidth + 4 }
        textFrame = frame(width: actualTitleWidth, height: ceil((font?.ascender ?? 11) - (font?.descender ?? -3)) + 2)
        if actualTitleWidth > 0 { x += actualTitleWidth + 4 }
        trailingSymbolView.frame = frame(width: fullTrailingWidth, height: 8)
    }

    private func updateContents() {
        let mapped = iconImage == nil && symbolName == nil
            ? themedIcon.flatMap(Self.systemSymbolName(forThemedIcon:)).flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
            : nil
        usesMappedSymbol = mapped != nil
        symbolView.image = iconImage
            ?? mapped?.withSymbolConfiguration(.init(pointSize: iconSize, weight: .regular))
            ?? symbolName.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        symbolView.symbolConfiguration = usesMappedSymbol ? nil : .init(pointSize: symbolPointSize, weight: .regular)
        iconView.isHidden = themedIcon == nil || symbolView.image != nil || content != nil
        symbolView.isHidden = symbolView.image == nil || content != nil
        trailingSymbolView.isHidden = trailingSymbolName == nil
        // macOS: a checked toolbar toggle shows its icon filled in the accent colour, as the Omnibar's active mode does.
        if isToggleStyle { iconView.isFilled = state != .off }
        trailingSymbolView.image = trailingSymbolName.flatMap {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil)
        }
        trailingSymbolView.symbolConfiguration = .init(pointSize: 8, weight: .medium)
        updateTrailingTint()
        invalidateIntrinsicContentSize()
        needsLayout = true
        needsDisplay = true
    }

    private func updateTrailingTint() {
        // macOS: AppBarButtonSubItemChevronForeground(Disabled) -> the secondary and tertiary label colours.
        trailingSymbolView.contentTintColor = isEnabled ? .secondaryLabelColor : .tertiaryLabelColor
    }

    public override var focusRingMaskBounds: NSRect { bounds }
    public override func drawFocusRingMask() { buttonPath(in: bounds).fill() }

    private func buttonPath(in rect: NSRect) -> NSBezierPath {
        if let leadingCornerRadius {
            let left = min(leadingCornerRadius, rect.height / 2, rect.width / 2)
            let right = min(cornerRadius, rect.height / 2, rect.width / 2)
            let path = NSBezierPath()
            path.move(to: NSPoint(x: rect.minX + left, y: rect.minY))
            path.appendArc(from: NSPoint(x: rect.maxX, y: rect.minY), to: NSPoint(x: rect.maxX, y: rect.maxY), radius: right)
            path.appendArc(from: NSPoint(x: rect.maxX, y: rect.maxY), to: NSPoint(x: rect.minX, y: rect.maxY), radius: right)
            path.appendArc(from: NSPoint(x: rect.minX, y: rect.maxY), to: NSPoint(x: rect.minX, y: rect.minY), radius: left)
            path.appendArc(from: NSPoint(x: rect.minX, y: rect.minY), to: NSPoint(x: rect.maxX, y: rect.minY), radius: left)
            path.close()
            return path
        }
        return NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
    }

    public override func draw(_ dirtyRect: NSRect) {
        let checked = isToggleStyle && state != .off
        let pressed = isEnabled && isHighlighted
        let hovered = isEnabled && pointerOver
        // macOS: WinUI's hover border and the checked state's double accent border -> a flat fill, as AppKit toolbar
        // buttons draw; the accent foreground and filled icon carry the checked state. WinUI's hex brushes -> system
        // fills and label colours, which follow Increase Contrast on their own.
        if hovered || pressed || checked {
            (pressed ? NSColor.tertiarySystemFill : NSColor.quaternarySystemFill).setFill()
            buttonPath(in: bounds).fill()
        }

        let foreground: NSColor = if !isEnabled {
            .tertiaryLabelColor
        } else if checked || isAccented {
            .controlAccentColor
        } else if pressed {
            .secondaryLabelColor
        } else {
            .labelColor
        }
        // macOS: SF Symbols draw hierarchically in the state's foreground, as AppKit toolbar items do.
        if usesMappedSymbol { symbolView.symbolConfiguration = .init(hierarchicalColor: foreground) }
        symbolView.contentTintColor = foreground
        trailingSymbolView.contentTintColor = foreground
        guard !visibleTitle.isEmpty, textFrame.width > 0 else { return }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byTruncatingTail
        (visibleTitle as NSString).draw(in: textFrame, withAttributes: [
            .font: font ?? NSFont.systemFont(ofSize: 14), .foregroundColor: foreground, .paragraphStyle: paragraph
        ])
    }
}

extension NSMenuItem {
    // macOS: macOS 27 hides menu item images unless the item asks to keep them; WinUI flyouts always show their glyph,
    // and tag colours and app icons carry information the title does not.
    public func setVisibleImage(_ image: NSImage?) {
        self.image = image
        if #available(macOS 27, *) { preferredImageVisibility = .visible }
    }
}
