// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: ContentDialog -> an NSAlert sheet. Its Copy code button copies without closing, as upstream cancels the
// primary click, and disappears once the login is confirmed.
@MainActor
final class GitHubLoginDialog: NSObject {
    private let viewModel: GitHubLoginDialogViewModel
    private let alert = NSAlert()
    private let userCodeContainer: NSStackView

    init(_ viewModel: GitHubLoginDialogViewModel) {
        self.viewModel = viewModel
        let link = NSButton(title: viewModel.loginUrl, target: nil, action: nil)
        link.isBordered = false
        link.contentTintColor = .linkColor
        let code = NSTextField(labelWithString: viewModel.userCode)
        code.font = .monospacedSystemFont(ofSize: 32, weight: .regular)
        code.isSelectable = true
        userCodeContainer = NSStackView(views: [link, code])
        userCodeContainer.orientation = .vertical
        userCodeContainer.alignment = .leading
        super.init()
        link.target = self
        link.action = #selector(openLoginUrl)
        alert.messageText = "ConnectGitHub".getLocalizedResource()
        alert.addButton(withTitle: "CopyCode".getLocalizedResource())
        alert.addButton(withTitle: "Close".getLocalizedResource())
        alert.buttons[0].image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        alert.buttons[0].imagePosition = .imageLeading
        alert.buttons[0].target = self
        alert.buttons[0].action = #selector(copyCode)
        userCodeContainer.frame.size = NSSize(width: 360, height: userCodeContainer.fittingSize.height)
        alert.accessoryView = userCodeContainer
        viewModel.changed = { [weak self] in self?.update() }
        update()
    }

    private func update() {
        alert.informativeText = viewModel.subtitle
        userCodeContainer.isHidden = viewModel.loginConfirmed
        alert.buttons[0].isHidden = viewModel.loginConfirmed
        alert.layout()
    }

    @objc private func openLoginUrl() {
        if let url = URL(string: viewModel.loginUrl) { NSWorkspace.shared.open(url) }
    }

    @objc private func copyCode() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(viewModel.userCode, forType: .string)
    }

    func showAsync() async {
        _ = await LibGit2Service.show(alert)
    }

    func hide() {
        if let parent = alert.window.sheetParent {
            parent.endSheet(alert.window)
        } else {
            NSApp.stopModal()
        }
    }
}
