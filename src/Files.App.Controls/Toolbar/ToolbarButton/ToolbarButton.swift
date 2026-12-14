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
    public var click: (() -> Void)?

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
    var cornerRadius: CGFloat = 4
    var leadingCornerRadius: CGFloat?
    var drawsHoverStroke = true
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
        symbolView.frame = frame(width: fullContentWidth, height: iconImage == nil ? symbolPointSize : iconSize)
        if let content {
            content.frame = frame(width: fullContentWidth, height: max(16, content.fittingSize.height))
        }
        if fullContentWidth > 0 { x += fullContentWidth + 4 }
        textFrame = frame(width: actualTitleWidth, height: ceil((font?.ascender ?? 11) - (font?.descender ?? -3)) + 2)
        if actualTitleWidth > 0 { x += actualTitleWidth + 4 }
        trailingSymbolView.frame = frame(width: fullTrailingWidth, height: 8)
    }

    private func updateContents() {
        iconView.isHidden = themedIcon == nil || iconImage != nil || content != nil
        symbolView.isHidden = (symbolName == nil && iconImage == nil) || content != nil
        trailingSymbolView.isHidden = trailingSymbolName == nil
        symbolView.image = iconImage ?? symbolName.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        symbolView.symbolConfiguration = .init(pointSize: symbolPointSize, weight: .regular)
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
        let appearance = effectiveAppearance
        let checked = isToggleStyle && state != .off
        let pressed = isEnabled && isHighlighted
        let hovered = isEnabled && pointerOver
        if hovered || pressed || checked {
            let fill: NSColor = pressed ? appearance.filesPressed : hovered ? appearance.filesPointerOver : .clear
            // macOS: WinUI checked-state accent brushes -> the user's AppKit accent.
            let stroke = checked
                ? (isEnabled ? NSColor.controlAccentColor : .disabledControlTextColor)
                : appearance.filesColor(0x0F000000, 0x12FFFFFF, contrast: .separatorColor)
            fill.setFill()
            let path = buttonPath(in: bounds.insetBy(dx: 0.5, dy: 0.5))
            path.fill()
            if checked || (drawsHoverStroke && hovered && !pressed) {
                stroke.setStroke()
                path.lineWidth = checked ? 2 : 1
                path.stroke()
            }
            if checked, isEnabled {
                appearance.filesColor(0xB3FFFFFF, 0xB3000000, contrast: .windowBackgroundColor).setStroke()
                NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 3, yRadius: 3).stroke()
            }
        }

        let foreground = if !isEnabled {
            appearance.filesColor(0x5C000000, 0x5DFFFFFF, contrast: .disabledControlTextColor)
        } else if checked {
            NSColor.controlAccentColor
        } else if pressed {
            appearance.filesColor(0x9E000000, 0xC5FFFFFF, contrast: .labelColor)
        } else {
            appearance.filesColor(0xE4000000, 0xFFFFFFFF, contrast: .labelColor)
        }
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
