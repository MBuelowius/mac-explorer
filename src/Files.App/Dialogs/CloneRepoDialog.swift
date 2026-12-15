// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: ContentDialog -> an NSAlert sheet whose Clone button follows the repository URL validation.
@MainActor
final class CloneRepoDialog: NSObject, NSTextFieldDelegate {
    private let viewModel: CloneRepoDialogViewModel
    private let alert = NSAlert()
    private let urlField = NSTextField()

    init(_ viewModel: CloneRepoDialogViewModel) {
        self.viewModel = viewModel
        super.init()
        alert.messageText = "CloneRepo".getLocalizedResource()
        alert.addButton(withTitle: "Clone".getLocalizedResource())
        alert.addButton(withTitle: "Cancel".getLocalizedResource())
        urlField.placeholderString = "https://github.com/files-community/Files"
        urlField.stringValue = viewModel.repoUrl
        urlField.delegate = self
        let stack = NSStackView(views: [NSTextField(labelWithString: "RepositoryURL".getLocalizedResource()), urlField])
        stack.orientation = .vertical
        stack.alignment = .leading
        urlField.widthAnchor.constraint(equalToConstant: 300).isActive = true
        stack.frame.size = NSSize(width: 300, height: stack.fittingSize.height)
        alert.accessoryView = stack
        alert.window.initialFirstResponder = urlField
        alert.buttons[0].isEnabled = viewModel.canCloneRepo
    }

    func controlTextDidChange(_ notification: Notification) {
        viewModel.repoUrl = urlField.stringValue
        alert.buttons[0].isEnabled = viewModel.canCloneRepo
    }

    func showAsync() async {
        guard await LibGit2Service.show(alert) == .alertFirstButtonReturn else { return }
        await viewModel.doCloneRepo()
    }
}
