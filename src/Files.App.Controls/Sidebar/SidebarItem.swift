// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

/// Horizontal grid of a sidebar row, from upstream's SidebarItem template: 4 px root padding, 1 px border, a 3 px
/// selection column, depth x 16 indent, a fixed 16 px chevron column, a 16 px icon after a 4 px margin, then the text
/// after 12 px (8 px on section headers). The chevron column is reserved on every row so headers with and without an
/// expander, and their children, line up.
struct SidebarItemLayout: Equatable {
    static let contentInset: CGFloat = 4 + 1 + 3
    static let trailingInset: CGFloat = 4 + 1
    static let decoratorWidth: CGFloat = 28
    static let textTrailingMargin: CGFloat = 12

    /// Leading edge of the 16 px chevron column, or nil when the owner collapses it.
    var chevronX: CGFloat?
    var iconX: CGFloat
    var textX: CGFloat

    init(depth: Int, isGroupHeader: Bool, supportsExpansion: Bool) {
        let indent = Self.contentInset + CGFloat(depth) * 16
        chevronX = supportsExpansion ? indent : nil
        // Upstream's OwnerDoesNotSupportExpansion state drops the chevron column and widens the icon margin to 8.
        iconX = supportsExpansion ? indent + 16 + 4 : indent + 8
        textX = iconX + 16 + (isGroupHeader ? 8 : 12)
    }
}

public final class SidebarItem: NSTableCellView {
    public var item: any ISidebarItemModel { didSet { updateContents() } }
    public var displayMode: SidebarDisplayMode { didSet { updateContents() } }
    public var itemInvoked: ((ItemInvokedEventArgs) -> Void)? {
        didSet { setAccessibilityRole(itemInvoked == nil ? .cell : .button) }
    }
    var accessibilityInvoke: (() -> Void)?
    var toggleExpansion: (() -> Void)?

    var gapAbove: CGFloat = 0 { didSet { updateVerticalAlignment() } }
    var isExpanded = false { didSet { updateChevron() } }

    private let depth: Int
    private let supportsExpansion: Bool
    private let showsChevron: Bool
    private var parts: [NSView] = []
    private var chevron: NSButton?
    private var centerYConstraints: [NSLayoutConstraint] = []

    public init(
        item: any ISidebarItemModel, displayMode: SidebarDisplayMode = .expanded,
        depth: Int = 0, supportsExpansion: Bool = true, showsChevron: Bool = false
    ) {
        self.item = item
        self.displayMode = displayMode
        self.depth = depth
        self.supportsExpansion = supportsExpansion
        self.showsChevron = showsChevron
        super.init(frame: .zero)
        setAccessibilityRole(.cell)
        // macOS: WinUI's sidebar item focus visuals -> the AppKit keyboard focus ring.
        focusRingType = .default
        updateContents()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    public override var isFlipped: Bool { true }
    public override var intrinsicContentSize: NSSize { .init(width: NSView.noIntrinsicMetric, height: 32) }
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
        chevron = nil
        centerYConstraints = []
        let presentation = item as? any ISidebarItemPresentationModel
        let title = presentation?.text ?? item.path ?? ""
        let compact = displayMode == .compact
        let group = item.isGroupHeader
        let opacity = presentation?.contentOpacity ?? 1
        setAccessibilityLabel(title)
        toolTip = presentation?.toolTip

        let icon = presentation?.iconElement ?? NSView()
        icon.setAccessibilityElement(false)
        place(icon, opacity: opacity)
        NSLayoutConstraint.activate([
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16)
        ])
        if compact {
            icon.centerXAnchor.constraint(equalTo: centerXAnchor).isActive = true
            textField = nil
            updateVerticalAlignment()
            return
        }

        let layout = SidebarItemLayout(depth: depth, isGroupHeader: group, supportsExpansion: supportsExpansion)
        icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: layout.iconX).isActive = true

        if let chevronX = layout.chevronX, showsChevron {
            let button = NSButton(image: NSImage(), target: self, action: #selector(chevronClicked))
            button.isBordered = false
            button.imagePosition = .imageOnly
            button.contentTintColor = .secondaryLabelColor
            // macOS: replaces the outline's own disclosure triangle, so it takes over that accessibility role.
            button.setAccessibilityRole(.disclosureTriangle)
            button.setAccessibilityLabel(title)
            place(button, opacity: opacity)
            NSLayoutConstraint.activate([
                button.leadingAnchor.constraint(equalTo: leadingAnchor, constant: chevronX),
                button.widthAnchor.constraint(equalToConstant: 16),
                button.heightAnchor.constraint(equalToConstant: 24)
            ])
            chevron = button
            updateChevron()
        }

        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 14, weight: group ? .semibold : .regular)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textField = label
        place(label, opacity: opacity)
        label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: layout.textX).isActive = true

        var textLimit = trailingAnchor
        var textLimitInset = SidebarItemLayout.trailingInset + SidebarItemLayout.textTrailingMargin
        if !group, let decorator = presentation?.itemDecorator {
            place(decorator, opacity: opacity)
            NSLayoutConstraint.activate([
                decorator.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SidebarItemLayout.trailingInset),
                decorator.widthAnchor.constraint(equalToConstant: SidebarItemLayout.decoratorWidth)
            ])
            textLimit = decorator.leadingAnchor
            textLimitInset = SidebarItemLayout.textTrailingMargin
        }
        label.trailingAnchor.constraint(lessThanOrEqualTo: textLimit, constant: -textLimitInset).isActive = true
        updateVerticalAlignment()
    }

    private func place(_ view: NSView, opacity: CGFloat) {
        view.translatesAutoresizingMaskIntoConstraints = false
        view.alphaValue = opacity
        addSubview(view)
        parts.append(view)
        let centerY = view.centerYAnchor.constraint(equalTo: topAnchor)
        centerY.isActive = true
        centerYConstraints.append(centerY)
    }

    private func updateChevron() {
        // macOS: upstream rotates one Segoe chevron 0 -> 90 degrees; the SF Symbols right and down chevrons show the same states.
        let name = isExpanded ? "chevron.down" : "chevron.right"
        chevron?.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        chevron?.setAccessibilityValue(isExpanded ? 1 : 0)
    }

    @objc private func chevronClicked() { toggleExpansion?() }

    private func updateVerticalAlignment() {
        // The row is 32 px plus the section gap above it; upstream's text sits 1 px high (bottom margin 2).
        for constraint in centerYConstraints {
            let isText = constraint.firstItem === textField
            constraint.constant = gapAbove + 16 - (isText ? 1 : 0)
        }
    }
}

final class SidebarItemRow: NSTableRowView {
    var showsSelection = false { didSet { needsDisplay = true } }
    var dropPosition: SidebarItemDropPosition? { didSet { needsDisplay = true } }
    var isPressed = false { didSet { needsDisplay = true } }
    private var pointerOver = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }
    override var isEmphasized: Bool { didSet { needsDisplay = true } }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(
            rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeInKeyWindow],
            owner: self, userInfo: nil
        )
        addTrackingArea(area)
        tracking = area
    }

    override func mouseEntered(with event: NSEvent) { pointerOver = true }
    override func mouseExited(with event: NSEvent) { pointerOver = false }

    override func drawSelection(in dirtyRect: NSRect) {}

    override func drawBackground(in dirtyRect: NSRect) {
        let row = NSRect(x: 4, y: bounds.maxY - 30, width: max(0, bounds.width - 8), height: 28)
        let outline = NSBezierPath(roundedRect: row, xRadius: 4, yRadius: 4)
        let appearance = effectiveAppearance
        if showsSelection {
            // macOS: with no ring around the sidebar, an accent-tinted selection shows the outline has keyboard
            // focus, as in AppKit source lists.
            let fill = if isEmphasized {
                NSColor.controlAccentColor.withAlphaComponent(0.22)
            } else if isPressed {
                appearance.filesColor(0x4DF9F9F9, 0x03FFFFFF, contrast: .selectedContentBackgroundColor)
            } else if pointerOver {
                appearance.filesColor(0x80F9F9F9, 0x0FFFFFFF, contrast: .selectedContentBackgroundColor)
            } else {
                appearance.filesColor(0xB3FFFFFF, 0x0FFFFFFF, contrast: .selectedContentBackgroundColor)
            }
            fill.setFill()
            // macOS: WinUI's selected-item hairline border dropped; a sidebar selection is a flat fill.
            outline.fill()
        } else if dropPosition == .center || isPressed || pointerOver {
            let background = if dropPosition == .center {
                appearance.filesColor(0x4DF9F9F9, 0x03FFFFFF, contrast: .selectedContentBackgroundColor)
            } else {
                isPressed ? appearance.filesPressed : appearance.filesPointerOver
            }
            background.setFill()
            outline.fill()
        }

        // macOS: WinUI selection and drag indicator accent -> the user's AppKit accent.
        NSColor.controlAccentColor.set()
        if showsSelection {
            NSBezierPath(rect: .init(x: row.minX, y: row.midY - 8, width: 3, height: 16)).fill()
        }
        switch dropPosition {
        case .center:
            outline.lineWidth = 2
            outline.stroke()
        case .top, .bottom:
            let y = dropPosition == .top ? row.minY - 2 : bounds.maxY - 2
            NSBezierPath(rect: .init(x: row.minX, y: y, width: row.width, height: 2)).fill()
        case nil:
            break
        }
    }
}
