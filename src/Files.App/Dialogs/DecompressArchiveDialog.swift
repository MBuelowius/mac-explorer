// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class DecompressArchiveDialog: IDialog {
    let viewModel: DecompressArchiveDialogViewModel
    private let alert = NSAlert()
    private var observers: [TextChangeObserver] = []

    init(_ viewModel: DecompressArchiveDialogViewModel) { self.viewModel = viewModel }

    func showAsync() async -> DialogResult {
        alert.messageText = "ExtractArchive".getLocalizedResource()
        let extractButton = alert.addButton(withTitle: "Extract".getLocalizedResource())
        alert.addButton(withTitle: "Cancel".getLocalizedResource()).keyEquivalent = "\u{1b}"
        var rows: [[NSView]] = []

        let pathBox = NSComboBox()
        pathBox.completes = true
        pathBox.addItems(withObjectValues: viewModel.previousExtractionLocations)
        pathBox.stringValue = viewModel.destinationFolderPath
        let browseButton = NSButton(title: "Browse".getLocalizedResource(), target: nil, action: nil)
        let openDestination = NSButton(checkboxWithTitle: "DecompressArchiveDialogOpenDestinationWhenComplete.Content"
            .getLocalizedResource(), target: nil, action: nil)
        if viewModel.showPathSelection {
            let pathRow = NSStackView(views: [pathBox, browseButton])
            pathBox.widthAnchor.constraint(equalToConstant: 260).isActive = true
            rows.append([NSTextField(labelWithString: "ExtractToPath".getLocalizedResource()), pathRow])
        }
        let passwordField = NSSecureTextField()
        if viewModel.isArchiveEncrypted {
            passwordField.placeholderString = "ArchivePassword".getLocalizedResource()
            rows.append([NSTextField(labelWithString: "Password".getLocalizedResource()), passwordField])
        }
        let encodingPopup = NSPopUpButton()
        if viewModel.isArchiveEncodingUndetermined {
            encodingPopup.addItems(withTitles: viewModel.encodingOptions.map(\.name))
            rows.append([NSTextField(labelWithString: "Encoding".getLocalizedResource()), encodingPopup])
        }
        if viewModel.showPathSelection { rows.append([NSGridCell.emptyContentView, openDestination]) }
        let grid = NSGridView(views: rows)
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline
        grid.frame.size = grid.fittingSize
        alert.accessoryView = grid

        let update = { [unowned self] in
            viewModel.destinationFolderPath = pathBox.stringValue
            extractButton.isEnabled = !viewModel.showPathSelection || viewModel.isDestinationPathValid
        }
        observers = [TextChangeObserver(pathBox, update), TextChangeObserver(browseButton) { [unowned self] in
            viewModel.selectDestination()
            pathBox.stringValue = viewModel.destinationFolderPath
            update()
        }]
        update()
        alert.window.initialFirstResponder = viewModel.isArchiveEncrypted ? passwordField : pathBox

        guard await DialogDisplayHelper.showAsync(alert) == .alertFirstButtonReturn else { return .none }
        viewModel.destinationFolderPath = pathBox.stringValue
        viewModel.openDestinationFolderOnCompletion = openDestination.state == .on
        if viewModel.isArchiveEncodingUndetermined {
            viewModel.selectedEncoding = viewModel.encodingOptions[encodingPopup.indexOfSelectedItem]
        }
        viewModel.password = passwordField.stringValue
        return .primary
    }

    func hide() { DialogDisplayHelper.hide(alert) }
}
