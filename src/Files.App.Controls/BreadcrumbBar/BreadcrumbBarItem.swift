// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

public final class BreadcrumbBarItem: NSView {
    public var title: String { didSet { updateButtons() } }
    public var content: NSView? { didSet { updateButtons() } }
    public var representedObject: Any?
    public var isEllipsis = false { didSet { updateButtons() } }
    public internal(set) var isLastItem = false
    public var isChevronVisible = true { didSet { updateButtons() } }
    public var itemToolTip: String? { didSet { updateButtons() } }
    public var chevronToolTip: String? { didSet { updateButtons() } }
    public var isEnabled = true { didSet { updateButtons() } }
    public var itemClicked: ((NSEvent?) -> Void)?
    public var chevronClicked: (() -> Void)?

    let contentButton = ToolbarButton()
    let chevronButton = ToolbarButton()
    var isRootItem = false { didSet { updateButtons() } }

    public init(title: String, content: NSView? = nil) {
        self.title = title
        self.content = content
        super.init(frame: .zero)
        for button in [contentButton, chevronButton] {
            button.minimumSize = .init(width: 0, height: 32)
            button.cornerRadius = 2
            button.drawsHoverStroke = false
            addSubview(button)
        }
        chevronButton.symbolName = "chevron.right"
        chevronButton.symbolPointSize = 10
        chevronButton.showsLabel = false
        chevronButton.setAccessibilityRole(.menuButton)
        contentButton.click = { [weak self] in self?.itemClicked?(NSApp.currentEvent) }
        chevronButton.click = { [weak self] in self?.chevronClicked?() }
        updateButtons()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func updateButtons() {
        contentButton.label = title
        contentButton.toolTip = itemToolTip ?? title
        contentButton.content = content
        contentButton.symbolName = isEllipsis ? "ellipsis" : nil
        contentButton.symbolPointSize = 16
        contentButton.showsLabel = !isEllipsis
        contentButton.setAccessibilityRole(isEllipsis ? .menuButton : .button)
        contentButton.contentInsets = .init(top: 0, left: isRootItem ? 16 : 8, bottom: 0, right: 8)
        contentButton.leadingCornerRadius = isRootItem ? 16 : nil
        contentButton.isEnabled = isEnabled
        chevronButton.label = chevronToolTip ?? String(localized: "Open folders in \(title)")
        chevronButton.isHidden = !isChevronVisible || isEllipsis
        chevronButton.isEnabled = isEnabled
        invalidateIntrinsicContentSize()
        needsLayout = true
        superview?.needsLayout = true
    }

    public override var intrinsicContentSize: NSSize {
        .init(
            width: contentButton.intrinsicContentSize.width
                + (chevronButton.isHidden ? 0 : 2 + chevronButton.intrinsicContentSize.width),
            height: 32
        )
    }

    public override func layout() {
        super.layout()
        let chevronWidth = chevronButton.isHidden ? 0 : min(chevronButton.intrinsicContentSize.width, bounds.width)
        let y = (bounds.height - 32) / 2
        contentButton.frame = NSRect(x: 0, y: y, width: max(0, bounds.width - chevronWidth - (chevronWidth > 0 ? 2 : 0)), height: 32)
        chevronButton.frame = NSRect(x: bounds.width - chevronWidth, y: y, width: chevronWidth, height: 32)
    }
}
