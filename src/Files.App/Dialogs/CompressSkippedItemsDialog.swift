// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

@MainActor
final class CompressSkippedItemsDialog: IDialog {
    let viewModel: CompressSkippedItemsDialogViewModel
    private let alert = NSAlert()

    init(_ viewModel: CompressSkippedItemsDialogViewModel) { self.viewModel = viewModel }

    func showAsync() async -> DialogResult {
        alert.messageText = "CompressSkippedItemsDialogTitle".getLocalizedResource()
        alert.informativeText = viewModel.description
        let rows = viewModel.items.map { item in
            let row = NSStackView(views: [
                NSImageView(image: NSWorkspace.shared.icon(forFile: item.sourcePath)),
                NSTextField(labelWithString: item.displayName)
            ])
            row.views[0].widthAnchor.constraint(equalToConstant: 20).isActive = true
            row.views[0].heightAnchor.constraint(equalToConstant: 20).isActive = true
            row.toolTip = item.sourcePath
            return row
        }
        let list = NSStackView(views: rows)
        list.orientation = .vertical
        list.alignment = .leading
        list.translatesAutoresizingMaskIntoConstraints = false
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: min(CGFloat(rows.count) * 26 + 8, 260)))
        let document = FlippedView()
        document.addSubview(list)
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: document.topAnchor, constant: 4),
            list.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -4),
        ])
        document.frame.size = NSSize(width: scroll.contentSize.width, height: list.fittingSize.height + 8)
        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        alert.accessoryView = scroll
        return await DialogDisplayHelper.showAsync(alert, buttons: [
            ("Skip".getLocalizedResource(), .primary), ("Cancel".getLocalizedResource(), .none)
        ])
    }

    func hide() { DialogDisplayHelper.hide(alert) }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
