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

    var gapAbove: CGFloat = 0 { didSet { updateVerticalAlignment() } }

    private var content: NSStackView?
    private var contentCenterY: NSLayoutConstraint?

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
        content?.removeFromSuperview()
        let presentation = item as? any ISidebarItemPresentationModel
        let title = presentation?.text ?? item.path ?? ""
        let compact = displayMode == .compact
        let group = item.isGroupHeader
        setAccessibilityLabel(title)
        toolTip = presentation?.toolTip
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 14, weight: group ? .semibold : .regular)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        textField = label

        var views: [NSView] = []
        if compact || !group {
            let icon = presentation?.iconElement ?? NSView()
            icon.translatesAutoresizingMaskIntoConstraints = false
            icon.setAccessibilityElement(false)
            views.append(icon)
        }
        if !compact { views.append(label) }
        let decorator = compact || group ? nil : presentation?.itemDecorator
        if let decorator { views.append(decorator) }
        let stack = NSStackView(views: views)
        stack.spacing = 12
        stack.alignment = .centerY
        stack.alphaValue = presentation?.contentOpacity ?? 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        content = stack
        let centerY = stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        contentCenterY = centerY
        updateVerticalAlignment()
        NSLayoutConstraint.activate([
            centerY,
            compact
                ? stack.centerXAnchor.constraint(equalTo: centerXAnchor)
                : stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: group ? 8 : 4),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4)
        ])
        if let icon = views.first, compact || !group {
            NSLayoutConstraint.activate([
                icon.widthAnchor.constraint(equalToConstant: 16),
                icon.heightAnchor.constraint(equalToConstant: 16)
            ])
        }
        decorator?.widthAnchor.constraint(equalToConstant: 28).isActive = true
    }

    private func updateVerticalAlignment() {
        let baseline = item.isGroupHeader || displayMode == .compact ? 0.0 : -1.0
        contentCenterY?.constant = gapAbove / 2 + baseline
    }
}

final class SidebarItemRow: NSTableRowView {
    var showsSelection = false { didSet { needsDisplay = true } }
    var dropPosition: SidebarItemDropPosition? { didSet { needsDisplay = true } }
    var isPressed = false { didSet { needsDisplay = true } }
    private var pointerOver = false { didSet { needsDisplay = true } }
    private var tracking: NSTrackingArea?

    override var isFlipped: Bool { true }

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
            let fill = if isPressed {
                appearance.filesColor(0x4DF9F9F9, 0x03FFFFFF, contrast: .selectedContentBackgroundColor)
            } else if pointerOver {
                appearance.filesColor(0x80F9F9F9, 0x0FFFFFFF, contrast: .selectedContentBackgroundColor)
            } else {
                appearance.filesColor(0xB3FFFFFF, 0x0FFFFFFF, contrast: .selectedContentBackgroundColor)
            }
            fill.setFill()
            outline.fill()
            appearance.filesColor(0x0F000000, 0x12FFFFFF, contrast: .separatorColor).setStroke()
            outline.stroke()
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
