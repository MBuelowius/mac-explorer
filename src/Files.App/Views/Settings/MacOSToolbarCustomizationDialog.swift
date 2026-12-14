// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine

// macOS: upstream opens a separate 760x560 window at the pointer with a Mica backdrop. Here it is a sheet on the
// window that asked for it, the native place for a modal editor, so the cursor placement and backdrop do not apply.
@MainActor
final class MacOSToolbarCustomizationDialog: ToolbarCustomizationDialog {
    func show(_ window: NSWindow?) async throws {
        guard let window, window.attachedSheet == nil else { return }
        let viewModel = ToolbarCustomizationViewModel()
        let sheet = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 760, height: 560), styleMask: [.titled, .resizable],
                             backing: .buffered, defer: false)
        sheet.title = "CustomizeToolbar".getLocalizedResource()
        sheet.contentMinSize = NSSize(width: 640, height: 400)
        sheet.contentView = ToolbarCustomizationPage(viewModel)
        let close = viewModel.closeRequested.sink { [weak window, weak sheet] in
            if let sheet { window?.endSheet(sheet) }
        }
        await window.beginSheet(sheet)
        close.cancel()
    }
}
