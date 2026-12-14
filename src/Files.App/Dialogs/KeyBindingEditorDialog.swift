// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: ContentDialog -> an NSAlert sheet whose primary button only ends the sheet once the binding is accepted.
@MainActor
final class KeyBindingEditorDialog: NSObject {
    private let viewModel: ActionsViewModel
    private let editingItem: ModifiableActionItem?
    private let alert = NSAlert()
    private let actionPickerComboBox = NSPopUpButton(frame: .zero, pullsDown: false)
    private let keyBindingEditorTextBox = NSTextField()
    private let validationInfoBar = NSTextField(wrappingLabelWithString: "")
    private var isValidKeyBinding: Bool
    private var keyMonitor: Any?

    var isAddMode: Bool { editingItem == nil }

    init(_ viewModel: ActionsViewModel, _ itemToEdit: ModifiableActionItem? = nil) {
        self.viewModel = viewModel
        editingItem = itemToEdit
        // Editing starts from the current binding, so saving is allowed right away.
        isValidKeyBinding = itemToEdit != nil
        super.init()

        alert.messageText = (isAddMode ? "AddCommand" : "Edit").getLocalizedResource()
        let primary = alert.addButton(withTitle: (isAddMode ? "Add" : "Save").getLocalizedResource())
        primary.target = self
        primary.action = #selector(primaryButtonClick)
        alert.addButton(withTitle: "Cancel".getLocalizedResource())

        let commandNameTextBlock = NSTextField(labelWithString: itemToEdit?.commandDescription ?? "")
        commandNameTextBlock.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        commandNameTextBlock.isHidden = isAddMode

        actionPickerComboBox.addItem(withTitle: "ChooseAnAction".getLocalizedResource())
        actionPickerComboBox.lastItem?.isEnabled = false
        actionPickerComboBox.autoenablesItems = false
        for item in viewModel.allActionItems { actionPickerComboBox.menu?.addItem(withTitle: item.commandDescription, action: nil, keyEquivalent: "") }
        actionPickerComboBox.target = self
        actionPickerComboBox.action = #selector(actionPickerSelectionChanged)
        actionPickerComboBox.isHidden = !isAddMode

        // Read-only and selectable, so it takes focus while every key press goes to the monitor below.
        keyBindingEditorTextBox.isEditable = false
        keyBindingEditorTextBox.isSelectable = true
        keyBindingEditorTextBox.stringValue = itemToEdit?.keyBinding.localizedLabel ?? ""
        keyBindingEditorTextBox.setAccessibilityLabel("KeyboardShortcuts".getLocalizedResource())
        validationInfoBar.textColor = .systemRed
        validationInfoBar.isHidden = true

        let stack = NSStackView(views: [actionPickerComboBox, commandNameTextBlock, keyBindingEditorTextBox, validationInfoBar])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        for view in stack.arrangedSubviews { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        stack.widthAnchor.constraint(equalToConstant: 320).isActive = true
        alert.accessoryView = NSView(frame: NSRect(origin: .zero, size: stack.fittingSize))
        alert.accessoryView?.fill(with: stack)
        updatePrimaryEnabled()
    }

    func show(for window: NSWindow) {
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Local monitors run on the main thread; NSEvent is not Sendable, so it crosses as unchecked.
            nonisolated(unsafe) let event = event
            let handled = MainActor.assumeIsolated { self?.keyBindingEditorTextBoxPreviewKeyDown(event) ?? false }
            return handled ? nil : event
        }
        alert.beginSheetModal(for: window) { [self] _ in
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
        }
        alert.window.initialFirstResponder = keyBindingEditorTextBox
        alert.window.makeFirstResponder(keyBindingEditorTextBox)
    }

    @objc private func actionPickerSelectionChanged() {
        let index = actionPickerComboBox.indexOfSelectedItem - 1
        viewModel.selectedActionItem = viewModel.allActionItems.indices.contains(index) ? viewModel.allActionItems[index] : nil
        updatePrimaryEnabled()
        if viewModel.selectedActionItem != nil { alert.window.makeFirstResponder(keyBindingEditorTextBox) }
    }

    // macOS: PreviewKeyDown -> a local key-down monitor, which sees Command chords before the menu bar and the sheet's
    // buttons do. Plain Tab and Escape pass through so the sheet stays usable from the keyboard.
    private func keyBindingEditorTextBoxPreviewKeyDown(_ event: NSEvent) -> Bool {
        let responder = alert.window.firstResponder
        guard event.window === alert.window,
              responder === keyBindingEditorTextBox || (responder as? NSTextView)?.delegate === keyBindingEditorTextBox else { return false }
        let modifiers = KeyModifiers(event.modifierFlags)
        if modifiers.isEmpty, [53, 48].contains(event.keyCode) { return false }

        guard let hotKey = HotKeyHelpers.hotKey(for: event), hotKey.key != .none, ![.mouse4, .mouse5].contains(hotKey.key) else {
            showValidation("KeybindingInvalidKeyNotification".getLocalizedResource())
            keyBindingEditorTextBox.stringValue = ""
            isValidKeyBinding = false
            updatePrimaryEnabled()
            return true
        }
        keyBindingEditorTextBox.stringValue = hotKey.localizedLabel
        validationInfoBar.isHidden = true
        isValidKeyBinding = true
        updatePrimaryEnabled()
        return true
    }

    private func updatePrimaryEnabled() {
        // Adding also requires an action to have been chosen from the picker
        alert.buttons.first?.isEnabled = isValidKeyBinding && (!isAddMode || viewModel.selectedActionItem != nil)
    }

    private func showValidation(_ message: String) {
        validationInfoBar.stringValue = message
        validationInfoBar.isHidden = false
    }

    @objc private func primaryButtonClick() {
        guard isValidKeyBinding, !keyBindingEditorTextBox.stringValue.isEmpty else {
            showValidation("KeybindingInvalidKeyNotification".getLocalizedResource())
            return
        }
        // The view model raises this flag when the chosen binding collides; reuse its own detection.
        viewModel.isAlreadyUsedTeachingTipOpened = false
        let item = editingItem ?? viewModel.selectedActionItem
        guard let item else { return }
        item.localizedKeyBindingLabel = keyBindingEditorTextBox.stringValue
        if isAddMode { viewModel.addNewKeyBinding() } else { viewModel.save(item) }

        if viewModel.isAlreadyUsedTeachingTipOpened {
            viewModel.isAlreadyUsedTeachingTipOpened = false
            showValidation("KeybindingAlreadyUsedNotification".getLocalizedResource())
            return
        }
        if isAddMode {
            // Reset the picker's scratch selection after a successful add
            item.localizedKeyBindingLabel = ""
            viewModel.selectedActionItem = nil
        }
        alert.window.sheetParent?.endSheet(alert.window, returnCode: .alertFirstButtonReturn)
    }
}
