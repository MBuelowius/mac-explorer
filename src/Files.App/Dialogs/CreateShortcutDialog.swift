// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class CreateShortcutDialog: IDialog {
    let viewModel: CreateShortcutDialogViewModel
    private let alert = NSAlert()
    private var observers: [TextChangeObserver] = []

    init(_ viewModel: CreateShortcutDialogViewModel) { self.viewModel = viewModel }

    func showAsync() async -> DialogResult {
        alert.messageText = "NewShortcutDialogTitle".getLocalizedResource()
        alert.informativeText = "NewShortcutDialogDescription".getLocalizedResource()
        let createButton = alert.addButton(withTitle: "Create".getLocalizedResource())
        alert.addButton(withTitle: "Cancel".getLocalizedResource()).keyEquivalent = "\u{1b}"

        let targetField = NSTextField(string: viewModel.shortcutTarget)
        targetField.placeholderString = viewModel.destinationPlaceholder
        let browseButton = NSButton(title: "Browse".getLocalizedResource(), target: nil, action: nil)
        let locationWarning = warningLabel("InvalidLocation")
        let nameField = NSTextField(string: viewModel.shortcutName ?? "")
        let nameWarning = warningLabel("InvalidFilename/Text")
        let symbolicLinkCheckBox = NSButton(checkboxWithTitle: "MacOS.CreateSymbolicLink".getLocalizedResource(), target: nil, action: nil)
        let targetRow = NSStackView(views: [targetField, browseButton])
        targetField.widthAnchor.constraint(equalToConstant: 280).isActive = true
        let stack = NSStackView(views: [
            NSTextField(labelWithString: "NewShortcutDialogPrompt".getLocalizedResource()), targetRow, locationWarning,
            NSTextField(labelWithString: "EnterAnItemName".getLocalizedResource()), nameField, nameWarning, symbolicLinkCheckBox
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        nameField.widthAnchor.constraint(equalTo: targetRow.widthAnchor).isActive = true
        stack.frame.size = stack.fittingSize
        alert.accessoryView = stack

        let update = { [unowned self] in
            locationWarning.isHidden = !viewModel.showWarningTip
            nameWarning.isHidden = !viewModel.showNameWarningTip
            symbolicLinkCheckBox.isEnabled = viewModel.destinationPathExists
            createButton.isEnabled = viewModel.isShortcutValid
        }
        let targetChanged = { [unowned self] in
            viewModel.shortcutTarget = targetField.stringValue
            nameField.stringValue = viewModel.shortcutName ?? ""
            update()
        }
        observers = [
            TextChangeObserver(targetField, targetChanged),
            TextChangeObserver(browseButton) { [unowned self] in
                viewModel.selectDestination()
                targetField.stringValue = viewModel.shortcutTarget
                targetChanged()
            },
            TextChangeObserver(nameField) { [unowned self] in
                viewModel.shortcutName = nameField.stringValue
                update()
            }
        ]
        update()
        alert.window.initialFirstResponder = targetField

        guard await DialogDisplayHelper.showAsync(alert) == .alertFirstButtonReturn else { return .none }
        viewModel.createsSymbolicLink = symbolicLinkCheckBox.isEnabled && symbolicLinkCheckBox.state == .on
        await viewModel.createShortcutAsync()
        return .primary
    }

    func hide() { DialogDisplayHelper.hide(alert) }

    private func warningLabel(_ key: String) -> NSTextField {
        let label = NSTextField(labelWithString: key.getLocalizedResource())
        label.textColor = .systemRed
        label.font = .preferredFont(forTextStyle: .caption1)
        return label
    }
}
