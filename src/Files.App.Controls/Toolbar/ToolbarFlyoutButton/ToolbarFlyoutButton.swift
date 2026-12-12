// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

public final class ToolbarFlyoutButton: ToolbarButton {
    public var flyout: (() -> NSMenu?)?

    public override init(label: String = "", themedIcon: String? = nil) {
        super.init(label: label, themedIcon: themedIcon)
        trailingSymbolName = "chevron.down"
        setAccessibilityRole(.menuButton)
        click = { [weak self] in self?.openFlyout() }
    }

    private func openFlyout() {
        guard let menu = flyout?(), menu.numberOfItems > 0 else { return }
        // macOS: WinUI toolbar MenuFlyout -> an AppKit NSMenu with system tracking and keyboard navigation.
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.maxY), in: self)
    }
}
