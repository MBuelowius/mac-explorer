// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class OmnibarModeSeparator: NSView {
    override func draw(_ dirtyRect: NSRect) {
        effectiveAppearance.filesColor(0x0F000000, 0x15FFFFFF, contrast: .separatorColor).setFill()
        NSBezierPath(rect: .init(x: 4, y: (bounds.height - 20) / 2, width: 1, height: 20)).fill()
    }
}
