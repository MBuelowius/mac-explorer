// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: ContentDialog -> an NSAlert sheet whose Create button follows the view model's branch name validation.
@MainActor
final class AddBranchDialog: NSObject, NSTextFieldDelegate {
    private let viewModel: AddBranchDialogViewModel
    private let alert = NSAlert()
    private let nameField = NSTextField()
    private let warning = NSTextField(labelWithString: "InvalidBranchName".getLocalizedResource())
    private let basedOn = NSPopUpButton()
    private let checkout = NSButton(checkboxWithTitle: "SwitchToNewBranch".getLocalizedResource(), target: nil, action: nil)

    init(_ viewModel: AddBranchDialogViewModel) {
        self.viewModel = viewModel
        super.init()
        alert.messageText = "CreateNewBranch".getLocalizedResource()
        alert.addButton(withTitle: "Create".getLocalizedResource())
        alert.addButton(withTitle: "Cancel".getLocalizedResource())
        nameField.placeholderString = "EnterName".getLocalizedResource()
        nameField.delegate = self
        warning.textColor = .systemRed
        warning.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        basedOn.addItems(withTitles: viewModel.branches)
        basedOn.selectItem(withTitle: viewModel.basedOn)
        checkout.state = viewModel.checkout ? .on : .off
        let stack = NSStackView(views: [
            NSTextField(labelWithString: "Name".getLocalizedResource()), nameField, warning,
            NSTextField(labelWithString: "BasedOn".getLocalizedResource()), basedOn, checkout
        ])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(12, after: warning)
        stack.setCustomSpacing(12, after: basedOn)
        for view in [nameField, basedOn] { view.widthAnchor.constraint(equalToConstant: 260).isActive = true }
        stack.frame.size = NSSize(width: 260, height: stack.fittingSize.height)
        alert.accessoryView = stack
        alert.window.initialFirstResponder = nameField
        viewModel.changed = { [weak self] in self?.update() }
        update()
    }

    private func update() {
        alert.buttons[0].isEnabled = viewModel.isBranchValid
        warning.isHidden = !viewModel.showWarningTip
    }

    func controlTextDidChange(_ notification: Notification) {
        viewModel.newBranchName = nameField.stringValue
    }

    func showAsync() async -> Bool {
        guard await LibGit2Service.show(alert) == .alertFirstButtonReturn else { return false }
        viewModel.basedOn = basedOn.titleOfSelectedItem ?? viewModel.basedOn
        viewModel.checkout = checkout.state == .on
        return true
    }
}
