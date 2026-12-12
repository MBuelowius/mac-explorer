// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

public final class ToolbarSeparator: NSView {
    public override var intrinsicContentSize: NSSize { .init(width: 9, height: NSView.noIntrinsicMetric) }

    public override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.filesColor(0x0F000000, 0x15FFFFFF, contrast: .separatorColor).setFill()
        NSBezierPath(rect: NSRect(x: 4, y: 4, width: 1, height: max(0, bounds.height - 8))).fill()
    }
}
