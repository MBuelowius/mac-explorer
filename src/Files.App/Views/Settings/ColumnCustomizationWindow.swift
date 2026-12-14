// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

// Creates the windows that customize the columns, sorting and grouping of DetailsLayoutPage.
// macOS: WindowEx with a custom title bar -> an NSWindow whose standard title bar shows the title; it follows the
// app theme through NSApp's appearance.
@MainActor
enum ColumnCustomizationWindow {
    private static var window: NSWindow?

    static func show(_ viewModel: ColumnCustomizationViewModel) {
        viewModel.closeRequested = show(ColumnCustomizationPage(viewModel), title: viewModel.title,
                                        size: NSSize(width: 640, height: 560), minSize: NSSize(width: 560, height: 480))
    }

    static func show(_ viewModel: LayoutPropertyPickerViewModel) {
        viewModel.closeRequested = show(LayoutPropertyPickerPage(viewModel), title: viewModel.title,
                                        size: NSSize(width: 480, height: 600), minSize: NSSize(width: 400, height: 400))
    }

    // Returns the action that closes the window.
    private static func show(_ page: NSView, title: String, size: NSSize, minSize: NSSize) -> () -> Void {
        window?.close()

        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .resizable],
                              backing: .buffered, defer: false)
        window.title = title
        window.contentMinSize = minSize
        window.isReleasedWhenClosed = false
        window.contentView = page

        // Opens at the pointer, kept inside the work area of the display under it.
        let pointer = NSEvent.mouseLocation
        if let area = (NSScreen.screens.first { NSMouseInRect(pointer, $0.frame, false) } ?? NSScreen.main)?.visibleFrame {
            let frame = window.frame
            window.setFrameOrigin(NSPoint(x: max(area.minX, min(area.maxX - frame.width, pointer.x)),
                                          y: max(area.minY, min(area.maxY - frame.height, pointer.y - frame.height))))
        }

        self.window = window
        window.makeKeyAndOrderFront(nil)
        return { [weak window] in window?.close() }
    }
}
