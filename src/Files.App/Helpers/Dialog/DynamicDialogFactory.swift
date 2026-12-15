// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: the Git dialogs of this factory (checkout and merge conflicts, branch deletion, clone and GitHub errors) are
// ported with the Git dialogs; CreateAlternateDataStream has no APFS counterpart (#19).
@MainActor
enum DynamicDialogFactory {
    static func getForPropertySaveErrorDialog() -> DynamicDialog {
        let viewModel = DynamicDialogViewModel()
        viewModel.titleText = "PropertySaveErrorDialogTitle".getLocalizedResource()
        viewModel.subtitleText = "PropertySaveErrorMessageText".getLocalizedResource()
        viewModel.primaryButtonText = "Retry".getLocalizedResource()
        viewModel.secondaryButtonText = "PropertySaveErrorDialog_SecondaryButtonText".getLocalizedResource()
        viewModel.closeButtonText = "Cancel".getLocalizedResource()
        return DynamicDialog(viewModel)
    }

    // macOS: ms-settings broad file system access -> the Full Disk Access pane of System Settings.
    static func getForConsentDialog() -> DynamicDialog {
        let viewModel = DynamicDialogViewModel()
        viewModel.titleText = "WelcomeDialogTitle".getLocalizedResource()
        viewModel.subtitleText = "WelcomeDialogTextBlockText".getLocalizedResource()
        viewModel.primaryButtonText = "WelcomeDialog_PrimaryButtonText".getLocalizedResource()
        viewModel.primaryButtonAction = { viewModel in
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
                NSWorkspace.shared.open(url)
            }
            viewModel.hide()
        }
        viewModel.dynamicButtons = .primary
        return DynamicDialog(viewModel)
    }

    static func getForShortcutNotFound(_ targetPath: String?) -> DynamicDialog {
        let viewModel = DynamicDialogViewModel()
        viewModel.titleText = "ShortcutCannotBeOpened".getLocalizedResource()
        viewModel.subtitleText = "DeleteShortcutDescription".getLocalizedFormatResource(targetPath ?? "")
        viewModel.primaryButtonText = "Delete".getLocalizedResource()
        viewModel.secondaryButtonText = "No".getLocalizedResource()
        viewModel.dynamicButtons = [.primary, .secondary]
        return DynamicDialog(viewModel)
    }

    static func getForCreateItemDialog(_ itemType: String, _ itemName: String?) -> DynamicDialog {
        let viewModel = DynamicDialogViewModel()
        let inputText = NSTextField()
        inputText.placeholderString = "EnterAnItemName".getLocalizedResource()
        inputText.setAccessibilityIdentifier("CreateItemDialogNameTextBox")
        // macOS: the TeachingTip warning -> a red line under the field.
        let warning = NSTextField(labelWithString: "InvalidFilename_Text".getLocalizedResource())
        warning.textColor = .systemRed
        warning.isHidden = true
        let updateDialogState = {
            let text = inputText.stringValue
            let isInputValid = FilesystemHelpers.isValidForFilename(text)
            warning.isHidden = text.isEmpty || isInputValid
            viewModel.dynamicButtonsEnabled = isInputValid ? [.primary, .cancel] : .cancel
            if isInputValid { viewModel.additionalData = text }
        }
        let observer = TextChangeObserver(inputText, updateDialogState)
        if itemType.caseInsensitiveCompare("Folder".getLocalizedResource()) == .orderedSame {
            inputText.stringValue = "NewFolder".getLocalizedResource()
        } else if let itemName {
            inputText.stringValue = FilesystemHelpers.filterRestrictedCharacters("CreateNewFile".getLocalizedFormatResource(itemName))
        }
        viewModel.titleText = "CreateNewItemTitle".getLocalizedFormatResource(itemType)
        viewModel.subtitleText = "EnterAnItemName".getLocalizedResource()
        viewModel.displayControl = stack([inputText, warning], width: 300)
        viewModel.displayControlOnLoaded = { _ in
            withExtendedLifetime(observer) {
                inputText.window?.makeFirstResponder(inputText)
                // Select the name without its extension, as the inline rename does.
                let stem = (inputText.stringValue as NSString).deletingPathExtension
                inputText.currentEditor()?.selectedRange = NSRange(location: 0, length: (stem.isEmpty ? inputText.stringValue : stem).utf16.count)
            }
        }
        viewModel.primaryButtonText = "Create".getLocalizedResource()
        viewModel.closeButtonText = "Cancel".getLocalizedResource()
        viewModel.dynamicButtons = [.primary, .cancel]
        updateDialogState()
        return DynamicDialog(viewModel)
    }

    static func getForCannotRunFileDialog() -> DynamicDialog {
        message("CannotRunFileDialogTitle".getLocalizedResource(), "CannotRunFileDialogText".getLocalizedResource(),
                primary: "OK".getLocalizedResource())
    }

    // macOS: Win32Process (name and PID) -> the names of the processes holding the file, when known.
    static func getForFileInUseDialog(_ lockingProcess: [String]? = nil) -> DynamicDialog {
        let viewModel = DynamicDialogViewModel()
        viewModel.titleText = "FileInUseDialogTitle".getLocalizedResource()
        viewModel.subtitleText = lockingProcess?.isEmpty == false
            ? "FileInUseByDialogText".getLocalizedFormatResource(lockingProcess!.joined(separator: ", "))
            : "FileInUseDialogText".getLocalizedResource()
        viewModel.primaryButtonText = "Retry".getLocalizedResource()
        viewModel.secondaryButtonText = "Skip".getLocalizedResource()
        return DynamicDialog(viewModel)
    }

    // AdditionalData holds [user name, password, "y" to save], or nil when cancelled.
    static func getForCredentialEntryDialog(_ path: String) -> DynamicDialog {
        let viewModel = DynamicDialogViewModel()
        var userAndPass = ["", "", "n"]
        let inputUsername = NSTextField()
        inputUsername.placeholderString = "CredentialDialogUserName_PlaceholderText".getLocalizedResource()
        let inputPassword = NSSecureTextField()
        inputPassword.placeholderString = "Password".getLocalizedResource()
        let saveCreds = NSButton(checkboxWithTitle: "NetworkAuthenticationSaveCheckbox".getLocalizedResource(), target: nil, action: nil)
        let observers = [
            TextChangeObserver(inputUsername) { userAndPass[0] = inputUsername.stringValue; viewModel.additionalData = userAndPass },
            TextChangeObserver(inputPassword) { userAndPass[1] = inputPassword.stringValue; viewModel.additionalData = userAndPass },
            TextChangeObserver(saveCreds) { userAndPass[2] = saveCreds.state == .on ? "y" : "n"; viewModel.additionalData = userAndPass }
        ]
        viewModel.titleText = "NetworkAuthenticationDialogTitle".getLocalizedResource()
        viewModel.primaryButtonText = "OK".getLocalizedResource()
        viewModel.closeButtonText = "Cancel".getLocalizedResource()
        viewModel.subtitleText = "NetworkAuthenticationDialogMessage".getLocalizedFormatResource(path)
        viewModel.displayControl = stack([inputUsername, inputPassword, saveCreds], width: 250)
        viewModel.additionalData = userAndPass
        viewModel.displayControlOnLoaded = { _ in withExtendedLifetime(observers) { inputUsername.window?.makeFirstResponder(inputUsername) } }
        viewModel.closeButtonAction = { viewModel in
            viewModel.additionalData = nil
            viewModel.hide()
        }
        return DynamicDialog(viewModel)
    }

    static func getForRenameRequiresHigherPermissions(_ path: String) -> DynamicDialog {
        let viewModel = DynamicDialogViewModel()
        viewModel.titleText = "ItemRenameFailed".getLocalizedResource()
        viewModel.subtitleText = "HigherPermissionsRequired".getLocalizedFormatResource(path)
        viewModel.primaryButtonText = "OK".getLocalizedResource()
        viewModel.secondaryButtonText = "EditPermissions".getLocalizedResource()
        viewModel.dynamicButtons = [.primary, .secondary]
        viewModel.secondaryButtonAction = { viewModel in
            viewModel.hide()
            let context = Ioc.default.getRequiredService(IContentPageContext.self)
            guard let page = context.shellPage,
                  page.listedItems.contains(where: { $0.itemPath == path }),
                  let properties = Ioc.default.getService(FilePropertiesHelpers.self) else { return }
            Task {
                await page.selectItem(path)
                try? await properties.openPropertiesWindow(page)
            }
        }
        return DynamicDialog(viewModel)
    }

    static func showForIDEErrorDialog(_ friendlyName: String) async {
        let dialog = message("IDENotLocatedTitle".getLocalizedResource(),
                             "IDENotLocatedContent".getLocalizedFormatResource(friendlyName),
                             primary: "OpenSettings".getLocalizedResource(), secondary: "Close".getLocalizedResource())
        _ = await dialog.showAsync()
        if dialog.dynamicResult == .primary {
            let commands = Ioc.default.getRequiredService(ICommandManager.self)
            try? await commands.openSettings.executeAsync(SettingsPageKind.devToolsPage.rawValue)
        }
    }

    private static func message(_ title: String, _ subtitle: String, primary: String, secondary: String? = nil) -> DynamicDialog {
        let viewModel = DynamicDialogViewModel()
        viewModel.titleText = title
        viewModel.subtitleText = subtitle
        viewModel.primaryButtonText = primary
        viewModel.secondaryButtonText = secondary
        viewModel.dynamicButtons = secondary == nil ? .primary : [.primary, .secondary]
        return DynamicDialog(viewModel)
    }

    static func stack(_ views: [NSView], width: CGFloat) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        for view in views where view is NSTextField { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        stack.widthAnchor.constraint(equalToConstant: width).isActive = true
        return stack
    }
}

// macOS: TextChanged/Checked event handlers -> a control's text-change notification or action.
@MainActor
final class TextChangeObserver: NSObject {
    private let handler: () -> Void
    private var token: NSObjectProtocol?

    init(_ control: NSControl, _ handler: @escaping () -> Void) {
        self.handler = handler
        super.init()
        if control is NSTextField {
            token = NotificationCenter.default.addObserver(forName: NSControl.textDidChangeNotification, object: control, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.handler() }
            }
        } else {
            control.target = self
            control.action = #selector(changed)
        }
    }

    @objc private func changed() { handler() }

    isolated deinit {
        if let token { NotificationCenter.default.removeObserver(token) }
    }
}
