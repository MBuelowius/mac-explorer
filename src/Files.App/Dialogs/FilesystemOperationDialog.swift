// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: ContentDialog with an item ListView -> an alert sheet whose accessory holds the item table. Conflicting rows
// carry an option menu and, for "Generate new name", an editable destination name.
@MainActor
final class FilesystemOperationDialog: NSObject, IDialog, NSTableViewDataSource, NSTableViewDelegate, NSTextFieldDelegate {
    let viewModel: FileSystemDialogViewModel
    private let alert = NSAlert()
    private let table = NSTableView()
    private let applyToAll = NSPopUpButton()
    private let chkPermanentlyDelete = NSButton(checkboxWithTitle: "DeleteItemsDialogPermanentlyDeleteCheckBox".getLocalizedResource(), target: nil, action: nil)
    private static let options: [FileNameConflictResolveOptionType] = [.generateNewName, .replaceExisting, .skip]

    init(_ viewModel: FileSystemDialogViewModel) {
        self.viewModel = viewModel
        viewModel.primaryButtonEnabled = true
        super.init()
    }

    func showAsync() async -> DialogResult {
        alert.messageText = viewModel.title ?? ""
        alert.informativeText = viewModel.description ?? ""
        let roles: [(DialogResult, String?)] = [(.primary, viewModel.primaryButtonText), (.secondary, viewModel.secondaryButtonText),
                                                (.none, viewModel.closeButtonText)]
        for case let (role, title?) in roles {
            let button = alert.addButton(withTitle: title)
            button.tag = role == .primary ? 1 : role == .secondary ? 2 : 0
            button.target = self
            button.action = #selector(buttonClick(_:))
            if role == .none || role == .secondary && viewModel.closeButtonText == nil { button.keyEquivalent = "\u{1b}" }
        }
        if viewModel.fileSystemDialogMode.isInDeleteMode {
            chkPermanentlyDelete.state = viewModel.deletePermanently ? .on : .off
            chkPermanentlyDelete.isEnabled = viewModel.isDeletePermanentlyEnabled
            chkPermanentlyDelete.target = self
            chkPermanentlyDelete.action = #selector(permanentlyDeleteChanged)
        }
        alert.accessoryView = makeContent()
        let changes = viewModel.propertyChanged.sink { [weak self] name in
            guard let self else { return }
            if name == "aggregatedResolveOption" { syncApplyToAll(); table.reloadData() }
            if name == "primaryButtonEnabled" { alert.buttons.first?.isEnabled = viewModel.primaryButtonEnabled }
        }
        let response = await DialogDisplayHelper.showAsync(alert)
        changes.cancel()
        let result: DialogResult = response.rawValue == 1 ? .primary : response.rawValue == 2 ? .secondary : .none
        if result == .primary { viewModel.saveConflictResolveOption() }
        return result
    }

    func hide() { DialogDisplayHelper.hide(alert) }

    @objc private func buttonClick(_ sender: NSButton) {
        alert.window.makeFirstResponder(nil)
        if sender.tag == 2 { viewModel.secondaryButtonClickCommand?() }
        DialogDisplayHelper.hide(alert, NSApplication.ModalResponse(rawValue: sender.tag))
    }

    @objc private func permanentlyDeleteChanged() { viewModel.deletePermanently = chkPermanentlyDelete.state == .on }

    private func makeContent() -> NSView {
        let conflicts = viewModel.fileSystemDialogMode.conflictsExist
        let column = NSTableColumn(identifier: .init("Item"))
        table.addTableColumn(column)
        table.headerView = nil
        table.rowHeight = 40
        table.style = .plain
        table.usesAlternatingRowBackgroundColors = false
        table.selectionHighlightStyle = .none
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel(viewModel.title)
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        let width: CGFloat = conflicts ? 560 : 400
        let height = min(CGFloat(viewModel.items.count) * (table.rowHeight + table.intercellSpacing.height) + 4, 240)
        scroll.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([scroll.widthAnchor.constraint(equalToConstant: width), scroll.heightAnchor.constraint(equalToConstant: height)])

        var views: [NSView] = []
        if conflicts {
            applyToAll.addItems(withTitles: ["Custom", "GenerateNewName", "ReplaceExisting", "Skip"].map { $0.getLocalizedResource() })
            applyToAll.target = self
            applyToAll.action = #selector(applyToAllChanged)
            applyToAll.setAccessibilityLabel("ApplyToAllConflictingItems".getLocalizedResource())
            syncApplyToAll()
            let row = NSStackView(views: [NSTextField(labelWithString: "ApplyToAllConflictingItems".getLocalizedResource()), applyToAll])
            views.append(row)
        }
        views.append(scroll)
        if viewModel.fileSystemDialogMode.isInDeleteMode { views.append(chkPermanentlyDelete) }
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.frame.size = stack.fittingSize
        return stack
    }

    private func syncApplyToAll() {
        let index = Self.options.firstIndex(of: viewModel.aggregatedResolveOption).map { $0 + 1 } ?? 0
        applyToAll.selectItem(at: index)
    }

    @objc private func applyToAllChanged() {
        let index = applyToAll.indexOfSelectedItem
        viewModel.aggregatedResolveOption = index == 0 ? .none : Self.options[index - 1]
    }

    func numberOfRows(in tableView: NSTableView) -> Int { viewModel.items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = viewModel.items[row]
        let icon = NSImageView(image: item.sourcePath.map { NSWorkspace.shared.icon(forFile: $0) } ?? NSImage())
        icon.imageScaling = .scaleProportionallyUpOrDown
        let name = NSTextField(labelWithString: item.displayName ?? "")
        name.lineBreakMode = .byTruncatingMiddle
        let detail = NSTextField(labelWithString: item.sourcePath ?? "")
        detail.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        detail.textColor = .secondaryLabelColor
        detail.lineBreakMode = .byTruncatingMiddle
        var trailing: [NSView] = []
        if let conflictItem = item as? FileSystemDialogConflictItemViewModel {
            detail.stringValue = "\(conflictItem.sourceDirectoryDisplayName ?? "") → \(conflictItem.destinationDirectoryDisplayName ?? "")"
            if conflictItem.conflictResolveOption == .generateNewName {
                // Clicking the destination name edits it, as upstream's NameStackPanel does.
                name.stringValue = conflictItem.destinationDisplayName ?? ""
                name.isEditable = true
                name.isSelectable = true
                name.tag = row
                name.delegate = self
                name.toolTip = "Rename".getLocalizedResource()
            }
            if conflictItem.isConflict {
                let option = NSPopUpButton()
                option.addItems(withTitles: Self.options.map { $0.resourceKey.getLocalizedResource() })
                option.selectItem(at: Self.options.firstIndex(of: conflictItem.conflictResolveOption) ?? 0)
                option.tag = row
                option.target = self
                option.action = #selector(itemOptionChanged(_:))
                option.setAccessibilityLabel(item.displayName)
                trailing.append(option)
            }
        }
        let text = NSStackView(views: [name, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 0
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let rowView = NSStackView(views: [icon] + [text] + trailing)
        rowView.spacing = 8
        rowView.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        icon.widthAnchor.constraint(equalToConstant: 24).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 24).isActive = true
        return rowView
    }

    @objc private func itemOptionChanged(_ sender: NSPopUpButton) {
        guard let conflictItem = viewModel.items[sender.tag] as? FileSystemDialogConflictItemViewModel else { return }
        conflictItem.conflictResolveOption = Self.options[sender.indexOfSelectedItem]
        table.reloadData(forRowIndexes: [sender.tag], columnIndexes: [0])
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField,
              let conflictItem = viewModel.items[field.tag] as? FileSystemDialogConflictItemViewModel else { return }
        let name = field.stringValue
        if FilesystemHelpers.isValidForFilename(name), viewModel.isNameAvailableForItem(conflictItem, name) {
            conflictItem.customName = name
        } else {
            field.stringValue = conflictItem.destinationDisplayName ?? ""
        }
    }
}

private extension FileNameConflictResolveOptionType {
    var resourceKey: String {
        switch self {
        case .generateNewName: "GenerateNewName"
        case .replaceExisting: "ReplaceExisting"
        case .skip: "Skip"
        case .none: "Custom"
        }
    }
}
