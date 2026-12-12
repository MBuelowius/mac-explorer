// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

public final class ToolbarSplitButton: NSView {
    public let primaryButton: ToolbarButton
    public let flyoutButton: ToolbarFlyoutButton

    public init(label: String, themedIcon: String?, flyoutLabel: String) {
        primaryButton = ToolbarButton(label: label, themedIcon: themedIcon)
        flyoutButton = ToolbarFlyoutButton(label: flyoutLabel)
        super.init(frame: .zero)
        flyoutButton.showsLabel = false
        addSubview(primaryButton)
        addSubview(flyoutButton)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    public override var intrinsicContentSize: NSSize {
        let primary = primaryButton.intrinsicContentSize
        let secondary = flyoutButton.intrinsicContentSize
        return NSSize(width: primary.width + secondary.width, height: max(primary.height, secondary.height))
    }

    public override func layout() {
        super.layout()
        let secondaryWidth = min(bounds.width, flyoutButton.intrinsicContentSize.width)
        primaryButton.frame = NSRect(x: 0, y: 0, width: bounds.width - secondaryWidth, height: bounds.height)
        flyoutButton.frame = NSRect(x: bounds.width - secondaryWidth, y: 0, width: secondaryWidth, height: bounds.height)
    }
}
