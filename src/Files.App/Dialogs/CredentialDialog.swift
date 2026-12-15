// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class CredentialDialog: NSObject, IDialog {
    let viewModel: CredentialDialogViewModel
    private let alert = NSAlert()
    private let userNameField = NSTextField()
    private let passwordField = NSSecureTextField()
    private let anonymousCheckBox = NSButton(checkboxWithTitle: "CredentialDialogAnonymous/Content".getLocalizedResource(), target: nil, action: nil)
    private let wrongPasswordLabel = NSTextField(labelWithString: "CredentialDialogIncorrectPassword".getLocalizedResource())

    init(_ viewModel: CredentialDialogViewModel) { self.viewModel = viewModel }

    func showAsync() async -> DialogResult {
        alert.messageText = "CredentialDialogDescription/Text".getLocalizedResource()
        let okButton = alert.addButton(withTitle: "OK".getLocalizedResource())
        alert.addButton(withTitle: "Cancel".getLocalizedResource()).keyEquivalent = "\u{1b}"
        // The OK button checks the password first and keeps the dialog open when it is wrong.
        okButton.target = self
        okButton.action = #selector(primaryButtonClick)
        userNameField.placeholderString = "CredentialDialogUserName/PlaceholderText".getLocalizedResource()
        userNameField.stringValue = viewModel.userName ?? ""
        passwordField.placeholderString = "Password".getLocalizedResource()
        anonymousCheckBox.target = self
        anonymousCheckBox.action = #selector(anonymousChanged)
        anonymousCheckBox.state = viewModel.isAnonymous ? .on : .off
        wrongPasswordLabel.textColor = .systemRed
        wrongPasswordLabel.isHidden = !viewModel.isWrongPassword
        var views: [NSView] = viewModel.passwordOnly ? [] : [userNameField]
        views += [passwordField, wrongPasswordLabel]
        if viewModel.canBeAnonymous { views.append(anonymousCheckBox) }
        for field in [userNameField, passwordField] { field.widthAnchor.constraint(equalToConstant: 260).isActive = true }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.frame.size = NSSize(width: 260, height: stack.fittingSize.height)
        alert.accessoryView = stack
        anonymousChanged()
        alert.window.initialFirstResponder = viewModel.passwordOnly ? passwordField : userNameField
        let response = await DialogDisplayHelper.showAsync(alert)
        return response == .alertFirstButtonReturn ? .primary : .none
    }

    func hide() { DialogDisplayHelper.hide(alert) }

    @objc private func anonymousChanged() {
        viewModel.isAnonymous = anonymousCheckBox.state == .on
        userNameField.isEnabled = !viewModel.isAnonymous
        passwordField.isEnabled = !viewModel.isAnonymous
    }

    @objc private func primaryButtonClick() {
        viewModel.userName = userNameField.stringValue
        let password = passwordField.stringValue
        guard let validator = viewModel.passwordValidator, !viewModel.isAnonymous else {
            viewModel.primaryButtonClick(password)
            DialogDisplayHelper.hide(alert, .alertFirstButtonReturn)
            return
        }
        alert.buttons[0].isEnabled = false
        Task {
            if await validator(password) {
                viewModel.primaryButtonClick(password)
                DialogDisplayHelper.hide(alert, .alertFirstButtonReturn)
            } else {
                viewModel.isWrongPassword = true
                wrongPasswordLabel.isHidden = false
                alert.buttons[0].isEnabled = true
            }
        }
    }
}
