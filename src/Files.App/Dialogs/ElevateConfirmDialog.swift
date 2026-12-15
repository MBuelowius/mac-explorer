// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: UAC elevation -> the system administrator prompt that follows a Yes; the shield glyph becomes the lock symbol.
@MainActor
final class ElevateConfirmDialog: IDialog {
    let viewModel: ElevateConfirmDialogViewModel
    private let alert = NSAlert()

    init(_ viewModel: ElevateConfirmDialogViewModel) { self.viewModel = viewModel }

    func showAsync() async -> DialogResult {
        alert.messageText = "ElevateConfirmDialog.Title".getLocalizedResource()
        alert.informativeText = "ElevateConfirmDialog.Content".getLocalizedResource()
        alert.icon = NSImage(systemSymbolName: "lock.shield", accessibilityDescription: nil)
        return await DialogDisplayHelper.showAsync(alert, buttons: [("Yes".getLocalizedResource(), .primary), ("No".getLocalizedResource(), .none)])
    }

    func hide() { DialogDisplayHelper.hide(alert) }
}
