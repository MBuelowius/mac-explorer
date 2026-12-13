// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import QuickLookUI

@MainActor
final class PreviewPopupService: IPreviewPopupService {
    private final class Panel: NSPanel {
        override func sendEvent(_ event: NSEvent) {
            if event.type == .keyDown && (event.keyCode == 49 || event.keyCode == 53) { orderOut(nil) }
            else { super.sendEvent(event) }
        }
    }

    private var panel: Panel?
    private var currentURL: URL?

    func togglePreviewPopupAsync(_ path: String) async throws {
        let url = URL(fileURLWithPath: path)
        if let panel, panel.isVisible, currentURL == url {
            panel.orderOut(nil)
            return
        }
        // macOS: Windows preview popup providers -> a native Quick Look view in an AppKit panel.
        if panel == nil {
            let panel = Panel(
                contentRect: NSRect(x: 0, y: 0, width: 720, height: 500),
                styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false
            )
            panel.isReleasedWhenClosed = false
            panel.center()
            panel.contentView = QLPreviewView(frame: panel.contentView?.bounds ?? .zero, style: .normal)
            self.panel = panel
        }
        guard let panel, let preview = panel.contentView as? QLPreviewView else { throw CocoaError(.featureUnsupported) }
        currentURL = url
        panel.title = FileManager.default.displayName(atPath: path)
        preview.previewItem = url as NSURL
        panel.makeKeyAndOrderFront(nil)
    }
}
