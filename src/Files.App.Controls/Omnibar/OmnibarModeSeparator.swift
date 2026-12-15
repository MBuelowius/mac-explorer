// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class OmnibarModeSeparator: NSView {
    override func draw(_ dirtyRect: NSRect) {
        // macOS: WinUI DividerStrokeColorDefault -> the system separator colour.
        NSColor.separatorColor.setFill()
        NSBezierPath(rect: .init(x: 4, y: (bounds.height - 20) / 2, width: 1, height: 20)).fill()
    }
}
