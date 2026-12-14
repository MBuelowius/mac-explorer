// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
final class ActionsPage: NSView {
    private let viewModel = ActionsViewModel()
    private let bindings = SettingsBindings()
    private let validKeyBindingsRepeater = NSStackView()
    private let restoreDefaultsConfirmationTeachingTip = NSPopover()
    private let deleteConfirmationTeachingTip = NSPopover()
    private var itemPendingDeletion: ModifiableActionItem?
    private var subscription: AnyCancellable?

    init() {
        super.init(frame: .zero)
        let vm = viewModel
        let b = bindings

        // macOS: SplitButton -> NSComboButton, with Restore defaults in its menu as in the split flyout.
        let menu = NSMenu()
        let restore = b.menuItem("RestoreDefaults".getLocalizedResource()) { vm.isResetAllConfirmationTeachingTipOpened = true }
        restore.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil)
        menu.addItem(restore)
        let addCommandSplitButton = NSComboButton(title: "AddCommand".getLocalizedResource(), menu: menu, target: nil, action: nil)
        b.onAction(addCommandSplitButton) { [weak self] in self?.showKeyBindingEditorDialog(nil) }

        let listLabel = NSTextField(labelWithString: "KeyboardShortcuts".getLocalizedResource())
        listLabel.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        let searchBox = NSSearchField()
        searchBox.placeholderString = "Search".getLocalizedResource()
        searchBox.sendsSearchStringImmediately = true
        searchBox.widthAnchor.constraint(equalToConstant: 240).isActive = true
        b.onAction(searchBox) { [weak searchBox] in vm.filterItems(searchBox?.stringValue ?? "") }
        let header = NSStackView(views: [listLabel, searchBox])
        header.spacing = 12
        listLabel.setContentHuggingPriority(.init(1), for: .horizontal)
        header.edgeInsets = .init(top: 12, left: 16, bottom: 12, right: 16)
        let divider = FillView(brush: "DividerStrokeColorDefaultBrush")
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
        validKeyBindingsRepeater.orientation = .vertical
        validKeyBindingsRepeater.spacing = 0
        validKeyBindingsRepeater.edgeInsets = .init(top: 4, left: 0, bottom: 4, right: 0)
        let itemsHeader = NSStackView(views: [header, divider, validKeyBindingsRepeater])
        itemsHeader.orientation = .vertical
        itemsHeader.spacing = 0
        for view in itemsHeader.arrangedSubviews { view.widthAnchor.constraint(equalTo: itemsHeader.widthAnchor).isActive = true }

        let page = SettingsPageLayout.stack([
            SettingsPageLayout.title("Actions".getLocalizedResource()),
            SettingsExpander(header: "Commands".getLocalizedResource(), icon: SettingsIcon.symbol("keyboard"),
                             content: addCommandSplitButton, itemsHeader: itemsHeader, isExpanded: true)
        ])
        fill(with: page)

        restoreDefaultsConfirmationTeachingTip.behavior = .transient
        restoreDefaultsConfirmationTeachingTip.contentViewController = confirmation("RestoreDefaultKeybindingsConfirmation") {
            vm.restoreDefaults()
        } no: {
            vm.isResetAllConfirmationTeachingTipOpened = false
        }
        deleteConfirmationTeachingTip.behavior = .transient
        deleteConfirmationTeachingTip.contentViewController = confirmation("DeleteKeyBindingConfirmation") { [weak self] in
            guard let self else { return }
            deleteConfirmationTeachingTip.close()
            if let item = itemPendingDeletion { vm.delete(item) }
            itemPendingDeletion = nil
        } no: { [weak self] in
            self?.deleteConfirmationTeachingTip.close()
        }
        b.observe { [weak self, weak addCommandSplitButton] in
            guard let self, let anchor = addCommandSplitButton else { return }
            let tip = restoreDefaultsConfirmationTeachingTip
            if vm.isResetAllConfirmationTeachingTipOpened, !tip.isShown, anchor.window != nil {
                tip.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
            } else if !vm.isResetAllConfirmationTeachingTipOpened, tip.isShown {
                tip.close()
            }
        }
        reloadItems()
        subscription = vm.propertyChanged.sink { [weak self] key in
            if key == "IsResetAllConfirmationTeachingTipOpened" { self?.bindings.refresh() } else { self?.reloadItems() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // ponytail: rows are rebuilt on every change instead of virtualized like the ItemsRepeater; a few hundred rows.
    private func reloadItems() {
        validKeyBindingsRepeater.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for item in viewModel.filteredActionItems {
            let row = itemRow(item)
            validKeyBindingsRepeater.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: validKeyBindingsRepeater.widthAnchor).isActive = true
        }
    }

    private func itemRow(_ item: ModifiableActionItem) -> NSView {
        let description = NSTextField(labelWithString: item.commandDescription)
        description.lineBreakMode = .byTruncatingTail
        description.toolTip = item.commandDescription
        description.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        description.setContentHuggingPriority(.init(1), for: .horizontal)
        // ponytail: the KeyboardShortcut key-cap control is not ported; the binding shows as its localized label.
        let keyboardShortcut = NSTextField(labelWithString: item.keyBindings.localizedLabel)
        keyboardShortcut.textColor = .secondaryLabelColor
        let edit = rowButton("pencil", "Edit")
        bindings.onAction(edit) { [weak self] in self?.showKeyBindingEditorDialog(item) }
        let delete = rowButton("trash", "Delete")
        bindings.onAction(delete) { [weak self, weak delete] in
            guard let self, let delete else { return }
            // Confirm before removing, anchored to the delete button
            itemPendingDeletion = item
            deleteConfirmationTeachingTip.show(relativeTo: delete.bounds, of: delete, preferredEdge: .minX)
        }
        let row = NSStackView(views: [description, keyboardShortcut, edit, delete])
        row.spacing = 12
        row.setCustomSpacing(4, after: edit)
        row.edgeInsets = .init(top: 0, left: 16, bottom: 0, right: 16)
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return row
    }

    private func rowButton(_ symbol: String, _ label: String) -> NSButton {
        let label = label.getLocalizedResource()
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label) ?? NSImage(), target: nil, action: nil)
        button.bezelStyle = .accessoryBarAction
        button.toolTip = label
        button.widthAnchor.constraint(equalToConstant: 32).isActive = true
        button.heightAnchor.constraint(equalToConstant: 32).isActive = true
        return button
    }

    // macOS: TeachingTip with Yes/No buttons -> a transient popover.
    private func confirmation(_ subtitle: String, yes: @escaping () -> Void, no: @escaping () -> Void) -> NSViewController {
        let message = NSTextField(wrappingLabelWithString: subtitle.getLocalizedResource())
        message.preferredMaxLayoutWidth = 296
        let yesButton = NSButton(title: "Yes".getLocalizedResource(), target: nil, action: nil)
        yesButton.bezelColor = .controlAccentColor
        bindings.onAction(yesButton, yes)
        let noButton = NSButton(title: "No".getLocalizedResource(), target: nil, action: nil)
        bindings.onAction(noButton, no)
        for button in [yesButton, noButton] { button.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true }
        let buttons = NSStackView(views: [yesButton, noButton])
        buttons.spacing = 8
        let stack = NSStackView(views: [message, buttons])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 8
        stack.edgeInsets = .init(top: 12, left: 12, bottom: 12, right: 12)
        let controller = NSViewController()
        controller.view = stack
        return controller
    }

    private func showKeyBindingEditorDialog(_ itemToEdit: ModifiableActionItem?) {
        guard let window else { return }
        KeyBindingEditorDialog(viewModel, itemToEdit).show(for: window)
    }
}
