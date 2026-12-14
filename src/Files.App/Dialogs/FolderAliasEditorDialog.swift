// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

// macOS: ContentDialog -> a document-modal sheet with the same fields, validation and buttons.
@MainActor
final class FolderAliasEditorDialog: NSObject, NSTextFieldDelegate {
    private let viewModel: FolderAliasesViewModel
    private let editingItem: FolderAliasItem?
    private let nameTextBox = NSTextField()
    private let pathTextBox = NSTextField()
    private let nameErrorTextBlock = NSTextField(wrappingLabelWithString: "")
    private let pathErrorTextBlock = NSTextField(wrappingLabelWithString: "")
    private let primaryButton: NSButton
    private let panel = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)

    private var aliasName: String { nameTextBox.stringValue.trimmingCharacters(in: .whitespaces) }
    private var aliasPath: String {
        pathTextBox.stringValue.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
    }

    init(_ viewModel: FolderAliasesViewModel, itemToEdit: FolderAliasItem? = nil) {
        self.viewModel = viewModel
        editingItem = itemToEdit
        primaryButton = NSButton(title: (itemToEdit == nil ? "Add" : "Save").getLocalizedResource(), target: nil, action: nil)
        super.init()

        let title = NSTextField(labelWithString: (itemToEdit == nil ? "AddAlias" : "Edit").getLocalizedResource())
        title.font = .systemFont(ofSize: 20, weight: .semibold)
        nameTextBox.placeholderString = "EnterName".getLocalizedResource()
        pathTextBox.placeholderString = "EnterFolderPath".getLocalizedResource()
        for (field, label) in [(nameTextBox, "Name"), (pathTextBox, "Folder")] {
            field.stringValue = (label == "Name" ? itemToEdit?.name : itemToEdit?.path) ?? ""
            field.delegate = self
            field.setAccessibilityLabel(label.getLocalizedResource())
        }
        for error in [nameErrorTextBlock, pathErrorTextBlock] {
            error.textColor = .systemRed
            error.font = .systemFont(ofSize: 12)
            error.isHidden = true
        }
        let browse = NSButton(title: "Browse".getLocalizedResource(), target: self, action: #selector(browseButtonClick))
        let pathRow = NSStackView(views: [pathTextBox, browse])
        pathTextBox.setContentHuggingPriority(.init(1), for: .horizontal)

        primaryButton.keyEquivalent = "\r"
        primaryButton.target = self
        primaryButton.action = #selector(primaryButtonClick)
        let cancel = NSButton(title: "Cancel".getLocalizedResource(), target: self, action: #selector(close))
        cancel.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: [cancel, primaryButton])

        let content = NSStackView(views: [
            title, field("Name", nameTextBox), nameErrorTextBlock, field("Folder", pathRow), pathErrorTextBlock, buttons
        ])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 4
        content.setCustomSpacing(12, after: title)
        content.setCustomSpacing(12, after: nameErrorTextBlock)
        content.setCustomSpacing(20, after: pathErrorTextBlock)
        content.edgeInsets = .init(top: 20, left: 24, bottom: 20, right: 24)
        for view in content.arrangedSubviews where view !== buttons && view !== title {
            view.widthAnchor.constraint(equalToConstant: 360).isActive = true
        }
        buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -24).isActive = true
        panel.contentView = content
        validate()
    }

    func tryShow(for window: NSWindow) {
        // The sheet's completion handler keeps the dialog alive until it closes.
        window.beginSheet(panel) { _ in _ = self }
    }

    private func field(_ header: String, _ control: NSView) -> NSView {
        let label = NSTextField(labelWithString: header.getLocalizedResource())
        let stack = NSStackView(views: [label, control])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        control.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    func controlTextDidChange(_ obj: Notification) { validate() }

    @objc private func browseButtonClick() {
        // macOS: the Win32 folder picker -> NSOpenPanel, starting on the Desktop as upstream does.
        let openPanel = NSOpenPanel()
        openPanel.canChooseDirectories = true
        openPanel.canChooseFiles = false
        openPanel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        openPanel.beginSheetModal(for: panel) { [weak self] response in
            guard let self, response == .OK, let url = openPanel.url else { return }
            pathTextBox.stringValue = url.path
            validate()
        }
    }

    private func validate() {
        let name = aliasName
        // FolderAliasHelpers.IsValidName: a name with no path separator.
        let error: String? =
            name.isEmpty ? nil :
            name.contains(where: { $0 == "/" || $0 == "\\" }) ? "FolderAliasNameInvalid".getLocalizedResource() :
            viewModel.isNameInUse(name, editingItem) ? "FolderAliasNameInUse".getLocalizedResource() :
            nil

        pathErrorTextBlock.isHidden = true
        nameErrorTextBlock.stringValue = error ?? ""
        nameErrorTextBlock.isHidden = error == nil
        primaryButton.isEnabled = error == nil && !name.isEmpty && !aliasPath.isEmpty
    }

    @objc private func primaryButtonClick() {
        // macOS: GetResolvedPath -> tilde expansion and standardizing, since paths here are POSIX paths.
        let resolvedPath = URL(fileURLWithPath: (aliasPath as NSString).expandingTildeInPath).standardizedFileURL.path
        var isDirectory: ObjCBool = false
        guard (aliasPath as NSString).expandingTildeInPath.hasPrefix("/"),
              FileManager.default.fileExists(atPath: resolvedPath, isDirectory: &isDirectory), isDirectory.boolValue else {
            pathErrorTextBlock.stringValue = "FolderAliasPathNotFound".getLocalizedResource()
            pathErrorTextBlock.isHidden = false
            return
        }
        let newItem = FolderAliasItem(name: aliasName, path: resolvedPath)
        if let editingItem { viewModel.replace(editingItem, newItem) } else { viewModel.add(newItem) }
        close()
    }

    @objc private func close() { panel.sheetParent?.endSheet(panel) }
}
