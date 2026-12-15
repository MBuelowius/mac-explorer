// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: ContentDialog -> an NSAlert sheet on the shell window. Return presses the primary button, Escape the close
// button; button clicks run the view model's actions, which end the sheet by calling hide().
@MainActor
final class DynamicDialog: NSObject, IDialog {
    let viewModel: DynamicDialogViewModel
    let alert = NSAlert()
    private var buttons: [(DynamicDialogButtons, NSButton)] = []

    var dynamicResult: DynamicDialogResult { viewModel.dynamicResult }

    init(_ dynamicDialogViewModel: DynamicDialogViewModel) {
        viewModel = dynamicDialogViewModel
        super.init()
    }

    func showAsync() async -> DialogResult {
        alert.messageText = viewModel.titleText ?? ""
        alert.informativeText = viewModel.subtitleText ?? ""
        let roles: [(DynamicDialogButtons, String?, Selector)] = [
            (.primary, viewModel.primaryButtonText, #selector(primaryButtonClick)),
            (.secondary, viewModel.secondaryButtonText, #selector(secondaryButtonClick)),
            (.cancel, viewModel.closeButtonText, #selector(closeButtonClick))
        ]
        for case let (role, title?, action) in roles {
            let button = alert.addButton(withTitle: title)
            button.target = self
            button.action = action
            if role == .cancel { button.keyEquivalent = "\u{1b}" }
            buttons.append((role, button))
        }
        if let control = viewModel.displayControl {
            control.frame.size = control.fittingSize
            alert.accessoryView = control
        }
        viewModel.hideDialog = { [weak self] in self?.hide() }
        viewModel.buttonsEnabledChanged = { [weak self] in self?.updateButtons() }
        updateButtons()
        if let onLoaded = viewModel.displayControlOnLoaded {
            Task { onLoaded(viewModel) }
        }
        _ = await DialogDisplayHelper.showAsync(alert)
        viewModel.hideDialog = nil
        viewModel.buttonsEnabledChanged = nil
        return switch viewModel.dynamicResult {
        case .primary: .primary
        case .secondary: .secondary
        case .cancel: .none
        }
    }

    func hide() { DialogDisplayHelper.hide(alert) }

    private func updateButtons() {
        for (role, button) in buttons { button.isEnabled = viewModel.dynamicButtonsEnabled.contains(role) }
    }

    @objc private func primaryButtonClick() { viewModel.primaryButtonCommand() }
    @objc private func secondaryButtonClick() { viewModel.secondaryButtonCommand() }
    @objc private func closeButtonClick() { viewModel.closeButtonCommand() }
}
