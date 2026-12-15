// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesAppControls
import Combine

@MainActor
final class TagsPage: NSView, NSTextFieldDelegate {
    fileprivate let viewModel = TagsViewModel()
    fileprivate let bindings = SettingsBindings()
    private let newTagTextBox = NSTextField()
    private let tagsList = NSStackView()
    private let deleteItemFlyout = NSPopover()
    private var rows: [TagRow] = []
    private var pendingDeletion: ListedTagViewModel?
    private var subscription: AnyCancellable?

    init() {
        super.init(frame: .zero)
        let vm = viewModel
        let b = bindings

        let newTag = NSButton(title: "NewTag".getLocalizedResource(), target: nil, action: nil)
        b.onAction(newTag) { [weak self] in
            vm.addTag()
            self?.newTagTextBox.stringValue = ""
            self?.window?.makeFirstResponder(self?.newTagTextBox)
        }
        let addTagGrid = addTagRow()
        b.observe { [weak addTagGrid] in addTagGrid?.isHidden = !vm.isCreatingNewTag }

        tagsList.orientation = .vertical
        tagsList.spacing = 0
        tagsList.edgeInsets = .init(top: 4, left: 0, bottom: 4, right: 0)
        let itemsHeader = NSStackView(views: [addTagGrid, tagsList])
        itemsHeader.orientation = .vertical
        itemsHeader.spacing = 0
        for view in itemsHeader.arrangedSubviews { view.widthAnchor.constraint(equalTo: itemsHeader.widthAnchor).isActive = true }

        let page = SettingsPageLayout.stack([
            SettingsPageLayout.title("FileTags".getLocalizedResource()),
            SettingsExpander(header: "FileTags".getLocalizedResource(), icon: SettingsIcon.symbol("tag"), content: newTag,
                             itemsHeader: itemsHeader, isExpanded: true)
        ])
        fill(with: page)

        deleteItemFlyout.behavior = .transient
        deleteItemFlyout.contentViewController = deleteConfirmation()
        reloadTags()
        subscription = vm.propertyChanged.sink { [weak self] key in
            switch key {
            case "Tags": self?.reloadTags()
            case "EditingTag": self?.rows.forEach { $0.update() }
            default: self?.bindings.refresh()
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // ponytail: no drag reordering of tags yet; the order is the order of creation.
    private func reloadTags() {
        rows.forEach { $0.removeFromSuperview() }
        rows = viewModel.tags.map { item in
            let row = TagRow(item, page: self)
            tagsList.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: tagsList.widthAnchor).isActive = true
            return row
        }
        bindings.refresh()
    }

    private func addTagRow() -> NSView {
        let vm = viewModel
        let title = NSTextField(labelWithString: "CreateNewTag".getLocalizedResource())
        title.setContentCompressionResistancePriority(.required, for: .horizontal)
        newTagTextBox.placeholderString = "Name".getLocalizedResource()
        newTagTextBox.delegate = self
        Self.preferWidth(200, of: newTagTextBox)
        let color = Self.colorPopup(bindings) { vm.newTag.color = $0 }
        bindings.observe { [weak color] in color.map { Self.select(vm.newTag.color, in: $0) } }

        let warning = Self.invalidNameWarning()
        bindings.observe { [weak warning] in warning?.isHidden = vm.newTag.isNameValid }
        let cancel = NSButton(title: "Cancel".getLocalizedResource(), target: nil, action: nil)
        bindings.onAction(cancel) { vm.cancelNewTag() }
        let create = NSButton(title: "Create".getLocalizedResource(), target: nil, action: nil)
        create.bezelColor = .controlAccentColor
        bindings.onAction(create) { vm.saveNewTag() }
        bindings.observe { [weak create] in create?.isEnabled = vm.newTag.canCommit }

        let row = NSStackView(views: [title, newTagTextBox, color, NSView(), warning, cancel, create])
        row.spacing = 12
        row.setCustomSpacing(20, after: newTagTextBox)
        row.arrangedSubviews[3].setContentHuggingPriority(.init(1), for: .horizontal)
        // macOS: 16pt instead of upstream's 32pt sides, so the row fits the settings column of a 1100pt window.
        row.edgeInsets = .init(top: 12, left: 16, bottom: 12, right: 16)
        let host = FillView(brush: "CardBackgroundFillColorDefaultBrush")
        host.fill(with: row)
        let divider = FillView(brush: "ControlElevationBorderBrush")
        host.addSubview(divider)
        divider.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            divider.leadingAnchor.constraint(equalTo: host.leadingAnchor), divider.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: host.bottomAnchor), divider.heightAnchor.constraint(equalToConstant: 1)
        ])
        return host
    }

    private func deleteConfirmation() -> NSViewController {
        let message = NSTextField(wrappingLabelWithString: "ConfirmDeleteTag".getLocalizedResource())
        message.alignment = .center
        message.preferredMaxLayoutWidth = 180
        message.widthAnchor.constraint(equalToConstant: 180).isActive = true
        let cancel = NSButton(title: "Cancel".getLocalizedResource(), target: nil, action: nil)
        bindings.onAction(cancel) { [weak self] in self?.deleteItemFlyout.close() }
        let delete = NSButton(title: "Delete".getLocalizedResource(), target: nil, action: nil)
        delete.bezelColor = .controlAccentColor
        bindings.onAction(delete) { [weak self] in
            guard let self else { return }
            deleteItemFlyout.close()
            if let item = pendingDeletion { viewModel.deleteExistingTag(item) }
            pendingDeletion = nil
        }
        let buttons = NSStackView(views: [cancel, delete])
        buttons.spacing = 8
        let stack = NSStackView(views: [message, buttons])
        stack.orientation = .vertical
        stack.spacing = 12
        stack.edgeInsets = .init(top: 12, left: 12, bottom: 12, right: 12)
        let controller = NSViewController()
        controller.view = stack
        return controller
    }

    fileprivate func editTag(_ row: TagRow) {
        viewModel.beginEdit(row.item)
        row.nameTextBox.stringValue = row.item.newName ?? ""
        window?.makeFirstResponder(row.nameTextBox)
    }

    fileprivate func preRemoveTag(_ row: TagRow, _ anchor: NSView) {
        pendingDeletion = row.item
        deleteItemFlyout.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    func controlTextDidChange(_ obj: Notification) {
        guard let field = obj.object as? NSTextField else { return }
        if field === newTagTextBox { viewModel.newTagNameChanged(field.stringValue) }
        else { viewModel.renameTextChanged(field.stringValue) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control !== newTagTextBox else { return false }
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            viewModel.commitChanges()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            viewModel.closeEdit()
            return true
        default:
            return false
        }
    }

    // macOS: the ColorPicker flyout -> a menu of the Finder label colours, named as Finder names them, since a Finder tag
    // only carries a label index and any other colour would show as the nearest label there.
    fileprivate static func colorPopup(_ bindings: SettingsBindings, _ onChange: @escaping (String) -> Void) -> NSPopUpButton {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        let names = NSWorkspace.shared.fileLabels
        for (index, rgb) in FileTagsHelper.finderLabelColors.enumerated() {
            let item = NSMenuItem(title: names.indices.contains(index + 1) ? names[index + 1] : "", action: nil, keyEquivalent: "")
            item.setVisibleImage(NSImage(systemSymbolName: "circle.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(paletteColors: [NSColor(argb: 0xFF00_0000 | rgb)])))
            popup.menu?.addItem(item)
        }
        popup.setAccessibilityLabel("TagColor".getLocalizedResource())
        popup.toolTip = "TagColor".getLocalizedResource()
        popup.setContentCompressionResistancePriority(.required, for: .horizontal)
        bindings.onAction(popup) { [weak popup] in
            guard let index = popup?.indexOfSelectedItem, FileTagsHelper.finderLabelColors.indices.contains(index) else { return }
            onChange(String(format: "#FF%06X", FileTagsHelper.finderLabelColors[index]))
        }
        return popup
    }

    // The name field gives up width first, so the labels and buttons beside it stay readable on a narrow page.
    fileprivate static func preferWidth(_ width: CGFloat, of field: NSTextField) {
        let preferred = field.widthAnchor.constraint(equalToConstant: width)
        preferred.priority = .defaultLow
        NSLayoutConstraint.activate([preferred, field.widthAnchor.constraint(greaterThanOrEqualToConstant: 80)])
    }

    fileprivate static func select(_ color: String, in popup: NSPopUpButton) {
        popup.selectItem(at: FileTagsHelper.finderLabel(forColor: color) - 1)
    }

    fileprivate static func invalidNameWarning() -> NSView {
        let icon = NSImageView(image: NSImage(systemSymbolName: "xmark.octagon.fill", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .systemRed
        let text = NSTextField(labelWithString: "InvalidTagNameWarning".getLocalizedResource())
        let warning = NSStackView(views: [icon, text])
        warning.spacing = 8
        warning.toolTip = "TagNameRules".getLocalizedResource()
        return warning
    }
}

// One ListView item of the TagsList template.
@MainActor
private final class TagRow: NSView {
    let item: ListedTagViewModel
    let nameTextBox = NSTextField()
    private let icon = NSImageView()
    private let tagName = NSTextField(labelWithString: "")
    private let editPanel: NSStackView
    private let actions: NSStackView
    private let editActions: NSStackView
    private let warning = TagsPage.invalidNameWarning()
    private let colorPicker: NSPopUpButton
    private let saveChangesButton = NSButton(title: "Save".getLocalizedResource(), target: nil, action: nil)

    init(_ item: ListedTagViewModel, page: TagsPage) {
        self.item = item
        let vm = page.viewModel
        let bindings = page.bindings
        colorPicker = TagsPage.colorPopup(bindings) { vm.editColorChanged($0) }

        icon.image = NSImage(systemSymbolName: "tag.fill", accessibilityDescription: nil)
        tagName.lineBreakMode = .byTruncatingTail
        tagName.widthAnchor.constraint(lessThanOrEqualToConstant: 200).isActive = true
        let label = NSStackView(views: [icon, tagName])
        label.spacing = 8

        nameTextBox.delegate = page
        nameTextBox.setAccessibilityLabel("Name".getLocalizedResource())
        TagsPage.preferWidth(200, of: nameTextBox)
        editPanel = NSStackView(views: [nameTextBox, colorPicker])
        editPanel.spacing = 16

        let edit = NSButton(title: "Edit".getLocalizedResource(), target: nil, action: nil)
        let delete = NSButton(title: "Delete".getLocalizedResource(), target: nil, action: nil)
        for button in [edit, delete] {
            button.bezelStyle = .accessoryBarAction
            button.isBordered = false
        }
        actions = NSStackView(views: [edit, delete])

        let cancel = NSButton(title: "Cancel".getLocalizedResource(), target: nil, action: nil)
        saveChangesButton.bezelColor = .controlAccentColor
        editActions = NSStackView(views: [warning, cancel, saveChangesButton])
        editActions.spacing = 12
        super.init(frame: .zero)

        bindings.onAction(edit) { [weak self, weak page] in if let self { page?.editTag(self) } }
        bindings.onAction(delete) { [weak self, weak page, weak delete] in
            if let self, let delete { page?.preRemoveTag(self, delete) }
        }
        bindings.onAction(cancel) { vm.closeEdit() }
        bindings.onAction(saveChangesButton) { vm.commitChanges() }

        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [label, editPanel, spacer, actions, editActions])
        row.spacing = 16
        row.edgeInsets = .init(top: 4, left: 24, bottom: 4, right: 24)
        fill(with: row)
        heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func update() {
        icon.contentTintColor = NSColor(argbHexString: item.newColor) ?? .secondaryLabelColor
        tagName.stringValue = item.tag.name ?? ""
        tagName.toolTip = item.tag.name
        editPanel.isHidden = !item.isEditing
        actions.isHidden = item.isEditing
        editActions.isHidden = !item.isEditing
        warning.isHidden = item.isNameValid
        saveChangesButton.isEnabled = item.canCommit
        TagsPage.select(item.newColor, in: colorPicker)
    }
}
