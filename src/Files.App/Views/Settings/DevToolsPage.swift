// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
final class DevToolsPage: NSView, NSTextFieldDelegate {
    private let viewModel = DevToolsViewModel()
    private let bindings = SettingsBindings()
    private let ideNameTextBox = NSTextField()
    private let idePathTextBox = NSTextField()
    private var subscription: AnyCancellable?

    init() {
        super.init(frame: .zero)
        let vm = viewModel
        let b = bindings
        let displayOpenIDE = "DisplayOpenIDE".getLocalizedResource()

        let expander = SettingsExpander(
            header: displayOpenIDE, icon: SettingsIcon.symbol("chevron.left.forwardslash.chevron.right"),
            content: b.popup(vm, items: vm.openInIDEOptions.map(\.1), selection: \.selectedOpenInIDEOption, label: displayOpenIDE),
            itemsHeader: ideConfig()
        )
        var rows: [NSView] = [SettingsPageLayout.title("DevTools".getLocalizedResource()), expander]
        if LibGit2Service.canConnectToGitHub, let git = Ioc.default.getService(IVersionControlService.self) {
            let connectTitle = "ConnectToGitHub".getLocalizedResource()
            let connect = NSButton(title: connectTitle, target: nil, action: nil)
            let disconnect = NSButton(title: "MacOS.DisconnectGitHub".getLocalizedResource(), target: nil, action: nil)
            disconnect.isEnabled = !git.getSavedCredentials().isEmpty
            b.onAction(connect) { [weak connect, weak disconnect] in
                connect?.isEnabled = false
                Task {
                    defer { connect?.isEnabled = true }
                    await git.requireGitAuthenticationAsync()
                    disconnect?.isEnabled = !git.getSavedCredentials().isEmpty
                }
            }
            b.onAction(disconnect) { [weak disconnect] in
                git.removeSavedCredentials()
                disconnect?.isEnabled = false
            }
            rows.append(SettingsCard(header: "GitHub", icon: SettingsIcon.symbol("person.crop.circle"),
                                     content: NSStackView(views: [connect, disconnect])))
        }
        fill(with: SettingsPageLayout.stack(rows))
        subscription = vm.propertyChanged.sink { [weak self] _ in self?.bindings.refresh() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // UpdateSourceTrigger=PropertyChanged: the view model validates on every keystroke.
    func controlTextDidChange(_ notification: Notification) {
        if notification.object as? NSTextField === ideNameTextBox { viewModel.ideName = ideNameTextBox.stringValue }
        else { viewModel.idePath = idePathTextBox.stringValue }
    }

    private func ideConfig() -> NSView {
        let vm = viewModel
        let b = bindings

        let nameValue = valueLabel()
        let pathValue = valueLabel()
        b.observe { [weak nameValue, weak pathValue] in
            nameValue?.stringValue = vm.ideName
            pathValue?.stringValue = vm.idePath
        }
        let grid = NSGridView(views: [[NSTextField(labelWithString: "Name".getLocalizedResource()), nameValue],
                                      [NSTextField(labelWithString: "PathOrAlias".getLocalizedResource()), pathValue]])
        grid.columnSpacing = 16
        grid.rowSpacing = 12
        grid.column(at: 0).width = 120
        let edit = NSButton(title: "Edit".getLocalizedResource(), target: nil, action: nil)
        edit.bezelStyle = .accessoryBarAction
        b.onAction(edit) { vm.doStartEditingIDE() }
        let display = NSStackView(views: [grid, edit])
        display.alignment = .centerY
        grid.setContentHuggingPriority(.init(1), for: .horizontal)

        for (field, placeholder) in [(ideNameTextBox, "Name"), (idePathTextBox, "IDEPathPlaceholder")] {
            field.placeholderString = placeholder.getLocalizedResource()
            field.delegate = self
            field.widthAnchor.constraint(equalToConstant: 300).isActive = true
        }
        ideNameTextBox.setAccessibilityLabel("Name".getLocalizedResource())
        idePathTextBox.setAccessibilityLabel("PathOrAlias".getLocalizedResource())
        // macOS: SplitButton -> NSComboButton, Browse as the primary action and Test integration in its menu.
        let testIDE = b.menuItem("TestIntegration".getLocalizedResource()) { vm.doTestIDE() }
        let pickIDEExe = NSComboButton(title: "Browse".getLocalizedResource(), menu: NSMenu(), target: nil, action: nil)
        pickIDEExe.menu.addItem(testIDE)
        pickIDEExe.menu.autoenablesItems = false
        b.onAction(pickIDEExe) { vm.doOpenFilePickerForIDE() }
        let cancel = NSButton(title: "Cancel".getLocalizedResource(), target: nil, action: nil)
        cancel.keyEquivalent = "\u{1b}"
        b.onAction(cancel) { vm.doCancelIDEChanges() }
        let save = NSButton(title: "Save".getLocalizedResource(), target: nil, action: nil)
        save.keyEquivalent = "\r"
        b.onAction(save) { vm.doSaveIDEChanges() }
        let buttons = NSStackView()
        buttons.setViews([cancel, save], in: .trailing)

        let editor = NSStackView(views: [
            header("Name"), ideNameTextBox,
            header("PathOrAlias"), NSStackView(views: [idePathTextBox, pickIDEExe]),
            buttons
        ])
        editor.orientation = .vertical
        editor.alignment = .leading
        editor.spacing = 4
        editor.setCustomSpacing(12, after: ideNameTextBox)
        editor.setCustomSpacing(12, after: editor.arrangedSubviews[3])
        buttons.widthAnchor.constraint(equalTo: editor.widthAnchor).isActive = true

        let invalidNameWarning = teachingTip("InvalidIDENameError")
        let invalidPathWarning = teachingTip("InvalidPath")
        b.observe { [weak self, weak display, weak editor, weak testIDE, weak save] in
            guard let self else { return }
            display?.isHidden = vm.isEditingIDEConfig
            editor?.isHidden = !vm.isEditingIDEConfig
            if ideNameTextBox.stringValue != vm.ideName { ideNameTextBox.stringValue = vm.ideName }
            if idePathTextBox.stringValue != vm.idePath { idePathTextBox.stringValue = vm.idePath }
            testIDE?.isEnabled = vm.isIDEPathValid
            save?.isEnabled = vm.canSaveIDEChanges
            show(invalidNameWarning, !vm.isIDENameValid, at: ideNameTextBox)
            show(invalidPathWarning, !vm.isIDEPathValid, at: idePathTextBox)
        }

        let stack = NSStackView(views: [display, editor])
        stack.orientation = .vertical
        for view in stack.arrangedSubviews { view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true }
        let host = NSView()
        host.fill(with: stack, insets: .init(top: 4, left: 28, bottom: 4, right: 0))
        return host
    }

    private func valueLabel() -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    private func header(_ key: String) -> NSTextField {
        NSTextField(labelWithString: key.getLocalizedResource())
    }

    // macOS: light-dismiss TeachingTip -> a transient popover below the text box (.maxY: text fields are flipped).
    private func teachingTip(_ title: String) -> NSPopover {
        let label = NSTextField(labelWithString: title.getLocalizedResource())
        let content = NSView()
        content.fill(with: label, insets: .init(top: 10, left: 12, bottom: 10, right: 12))
        let controller = NSViewController()
        controller.view = content
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = controller
        return popover
    }

    private func show(_ popover: NSPopover, _ isOpen: Bool, at anchor: NSView) {
        if isOpen, !popover.isShown, anchor.window != nil, !anchor.isHiddenOrHasHiddenAncestor {
            popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        } else if !isOpen, popover.isShown {
            popover.close()
        }
    }
}
