// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

// Creates the window that customizes the columns and sorting of DetailsLayoutPage.
// macOS: WindowEx with a custom title bar -> an NSWindow whose standard title bar shows the title; it follows the
// app theme through NSApp's appearance.
@MainActor
enum ColumnCustomizationWindow {
    private static var window: NSWindow?

    static func show(_ viewModel: ColumnCustomizationViewModel) {
        window?.close()

        let size = NSSize(width: 640, height: 560)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.title = viewModel.title
        window.contentMinSize = NSSize(width: 560, height: 480)
        window.isReleasedWhenClosed = false
        window.contentView = ColumnCustomizationPage(viewModel)
        viewModel.closeRequested = { [weak window] in window?.close() }

        // Opens at the pointer, kept inside the work area of the display under it.
        let pointer = NSEvent.mouseLocation
        if let area = (NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main)?.visibleFrame {
            let frame = window.frame
            window.setFrameOrigin(NSPoint(x: max(area.minX, min(area.maxX - frame.width, pointer.x)),
                                          y: max(area.minY, min(area.maxY - frame.height, pointer.y - frame.height))))
        }

        self.window = window
        window.makeKeyAndOrderFront(nil)
    }
}
