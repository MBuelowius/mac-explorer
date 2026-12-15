// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class BulkRenameDialog: IDialog {
    let viewModel: BulkRenameDialogViewModel
    private let alert = NSAlert()
    private var observer: TextChangeObserver?

    init(_ viewModel: BulkRenameDialogViewModel) { self.viewModel = viewModel }

    func showAsync() async -> DialogResult {
        alert.messageText = "BulkRename".getLocalizedResource()
        let renameButton = alert.addButton(withTitle: "Rename".getLocalizedResource())
        alert.addButton(withTitle: "Cancel".getLocalizedResource()).keyEquivalent = "\u{1b}"
        let nameField = NSTextField(string: viewModel.fileName)
        nameField.placeholderString = "EnterName".getLocalizedResource()
        let warning = NSTextField(labelWithString: "InvalidFilename/Text".getLocalizedResource())
        warning.textColor = .systemRed
        warning.font = .preferredFont(forTextStyle: .caption1)
        let previewText = NSTextView()
        previewText.isEditable = false
        previewText.drawsBackground = false
        previewText.textColor = .secondaryLabelColor
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 360, height: 160))
        scroll.documentView = previewText
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        previewText.frame.size.width = scroll.contentSize.width
        previewText.autoresizingMask = .width
        let grid = NSGridView(views: [
            [NSTextField(labelWithString: "Name".getLocalizedResource()), nameField],
            [NSGridCell.emptyContentView, warning]
        ])
        grid.rowAlignment = .firstBaseline
        grid.column(at: 1).width = 280
        let stack = NSStackView(views: [grid, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.frame.size = NSSize(width: 360, height: grid.fittingSize.height + 168)
        alert.accessoryView = stack

        let update = { [unowned self] in
            viewModel.fileName = nameField.stringValue
            warning.isHidden = !viewModel.showNameWarning
            renameButton.isEnabled = viewModel.isNameValid
            previewText.string = viewModel.preview.map { "\($0.old)  \u{2192}  \($0.new)" }.joined(separator: "\n")
        }
        observer = TextChangeObserver(nameField, update)
        update()
        alert.window.initialFirstResponder = nameField

        guard await DialogDisplayHelper.showAsync(alert) == .alertFirstButtonReturn else { return .none }
        await viewModel.commitRenameAsync()
        return .primary
    }

    func hide() { DialogDisplayHelper.hide(alert) }
}
