// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class FileTooLargeDialog: IDialog {
    let viewModel: FileTooLargeDialogViewModel
    private let alert = NSAlert()

    init(_ viewModel: FileTooLargeDialogViewModel) { self.viewModel = viewModel }

    func showAsync() async -> DialogResult {
        alert.messageText = "CopyFailureFileToLarge".getLocalizedResource()
        let list = NSTextView()
        list.string = viewModel.paths.joined(separator: "\n")
        list.isEditable = false
        list.drawsBackground = false
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: min(CGFloat(viewModel.paths.count) * 20 + 8, 300)))
        scroll.documentView = list
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        list.frame.size.width = scroll.contentSize.width
        list.autoresizingMask = .width
        alert.accessoryView = scroll
        return await DialogDisplayHelper.showAsync(alert, buttons: [("OK".getLocalizedResource(), .primary)])
    }

    func hide() { DialogDisplayHelper.hide(alert) }
}
