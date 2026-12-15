// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

public final class SidebarItem: NSTableCellView {
    public var item: any ISidebarItemModel { didSet { updateContents() } }
    public var displayMode: SidebarDisplayMode { didSet { updateContents() } }
    public var itemInvoked: ((ItemInvokedEventArgs) -> Void)? {
        didSet { setAccessibilityRole(itemInvoked == nil ? .cell : .button) }
    }
    var accessibilityInvoke: (() -> Void)?

    private var parts: [NSView] = []

    // macOS: template symbols take the accent colour, as in Finder's sidebar, and the row's own white on an
    // emphasized selection, where accent on accent would vanish.
    public override var backgroundStyle: NSView.BackgroundStyle {
        didSet { updateIconTint() }
    }

    private func updateIconTint() {
        imageView?.contentTintColor = backgroundStyle == .emphasized ? nil : .controlAccentColor
    }

    public init(item: any ISidebarItemModel, displayMode: SidebarDisplayMode = .expanded) {
        self.item = item
        self.displayMode = displayMode
        super.init(frame: .zero)
        setAccessibilityRole(.cell)
        // macOS: WinUI's sidebar item focus visuals -> the AppKit keyboard focus ring.
        focusRingType = .default
        updateContents()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    public override var acceptsFirstResponder: Bool { itemInvoked != nil }
    public override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: 4, dy: 2) }

    public override func drawFocusRingMask() {
        NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 4, yRadius: 4).fill()
    }

    public override func mouseDown(with event: NSEvent) {
        if let itemInvoked { itemInvoked(.init(item: item, pointerEvent: event)) }
        else { super.mouseDown(with: event) }
    }

    public override func keyDown(with event: NSEvent) {
        if let itemInvoked, event.keyCode == 36 || event.keyCode == 49 || event.keyCode == 76 {
            itemInvoked(.init(item: item, pointerEvent: event))
        } else {
            super.keyDown(with: event)
        }
    }

    public override func accessibilityPerformPress() -> Bool {
        if let itemInvoked { itemInvoked(.init(item: item, pointerEvent: nil)) }
        else if let accessibilityInvoke { accessibilityInvoke() }
        else { return super.accessibilityPerformPress() }
        return true
    }

    private func updateContents() {
        parts.forEach { $0.removeFromSuperview() }
        parts = []
        imageView = nil
        textField = nil
        let presentation = item as? any ISidebarItemPresentationModel
        let title = presentation?.text ?? item.path ?? ""
        let compact = displayMode == .compact
        let opacity = presentation?.contentOpacity ?? 1
        setAccessibilityLabel(title)
        toolTip = presentation?.toolTip

        // macOS: section headers are source-list group rows, title only, as in Finder; the icon stays for the
        // compact pane, where it is the only thing to click.
        if item.isGroupHeader && !compact {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .semibold)
            label.textColor = .secondaryLabelColor
            label.lineBreakMode = .byTruncatingTail
            textField = label
            place(label, opacity: opacity)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: leadingAnchor),
                label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor)
            ])
            return
        }

        let icon = presentation?.iconElement ?? NSView()
        icon.setAccessibilityElement(false)
        place(icon, opacity: opacity)
        // macOS: symbols sit centred in a fixed column so labels line up whatever the glyph's width, as in Finder;
        // other icons keep upstream's 16 px box.
        // ponytail: 20 pt suits the Medium sidebar icon size; derive it from rowSizeStyle if Small or Large look off.
        if let symbol = icon as? NSImageView {
            imageView = symbol
            symbol.widthAnchor.constraint(equalToConstant: 20).isActive = true
            updateIconTint()
        } else {
            NSLayoutConstraint.activate([
                icon.widthAnchor.constraint(equalToConstant: 16),
                icon.heightAnchor.constraint(equalToConstant: 16)
            ])
        }
        if compact {
            icon.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
            return
        }
        icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2).isActive = true

        let label = NSTextField(labelWithString: title)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textField = label
        place(label, opacity: opacity)
        label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6).isActive = true

        var textLimit = trailingAnchor
        if let decorator = presentation?.itemDecorator {
            place(decorator, opacity: opacity)
            NSLayoutConstraint.activate([
                decorator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                decorator.widthAnchor.constraint(equalToConstant: 28)
            ])
            textLimit = decorator.leadingAnchor
        }
        label.trailingAnchor.constraint(lessThanOrEqualTo: textLimit, constant: -4).isActive = true
    }

    private func place(_ view: NSView, opacity: CGFloat) {
        view.translatesAutoresizingMaskIntoConstraints = false
        view.alphaValue = opacity
        addSubview(view)
        parts.append(view)
        view.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
    }
}

// macOS: the outline draws the source-list selection itself; this row only adds upstream's drop indicators.
final class SidebarItemRow: NSTableRowView {
    var dropPosition: SidebarItemDropPosition? { didSet { needsDisplay = true } }

    override var isFlipped: Bool { true }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        guard let dropPosition else { return }
        // macOS: WinUI drag indicator accent -> the user's AppKit accent.
        NSColor.controlAccentColor.set()
        let row = bounds.insetBy(dx: 10, dy: 1)
        switch dropPosition {
        case .center:
            let outline = NSBezierPath(roundedRect: row, xRadius: 5, yRadius: 5)
            outline.lineWidth = 2
            outline.stroke()
        case .top, .bottom:
            let y = dropPosition == .top ? bounds.minY : bounds.maxY - 2
            NSBezierPath(rect: .init(x: row.minX, y: y, width: row.width, height: 2)).fill()
        }
    }
}
