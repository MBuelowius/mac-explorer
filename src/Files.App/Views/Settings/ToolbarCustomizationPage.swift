// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine
import FilesAppControls

// macOS: TreeView -> NSOutlineView and the reorderable ListView -> an NSTableView with a column header; both use
// AppKit drag and drop. Double-clicking an available item adds it at the end, so the mouse is not the only way in.
// ponytail: the compact layout below 640pt (picker label above the menu) is left out; the sheet's minimum is 640pt.
@MainActor
final class ToolbarCustomizationPage: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private static let availableItemType = NSPasteboard.PasteboardType("local.mac-explorer.toolbar-available-item")
    private static let addedRowType = NSPasteboard.PasteboardType("local.mac-explorer.toolbar-added-row")

    private let viewModel: ToolbarCustomizationViewModel
    private let bindings = SettingsBindings()
    private let toolbarModeComboBox = NSPopUpButton(frame: .zero, pullsDown: false)
    private let availableToolbarItemsTree = NSOutlineView()
    private let toolbarItemsList = NSTableView()
    private let previewCommandBar = FilesAppControls.Toolbar(
        accessibilityLabel: "Toolbar".getLocalizedResource(), overflowLabel: "MoreOptions".getLocalizedResource()
    )
    private let toolbarViewModel = ToolbarViewModel()
    private var draggedAvailableItem: ToolbarItemDescriptor?
    private var subscriptions: Set<AnyCancellable> = []

    init(_ viewModel: ToolbarCustomizationViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        let vm = viewModel

        let title = NSTextField(labelWithString: "CustomizeToolbar".getLocalizedResource())
        title.font = .systemFont(ofSize: 12)

        let toolbarModeLabel = NSTextField(labelWithString: "ChooseToolbarModeToCustomize".getLocalizedResource())
        for context in vm.toolbarContexts { toolbarModeComboBox.menu?.addItem(withTitle: context.value, action: nil, keyEquivalent: "") }
        toolbarModeComboBox.setAccessibilityLabel("ChooseToolbarModeToCustomize".getLocalizedResource())
        toolbarModeComboBox.widthAnchor.constraint(equalToConstant: 240).isActive = true
        bindings.onAction(toolbarModeComboBox) { [weak self] in
            guard let self else { return }
            vm.selectedToolbarContextId = vm.toolbarContexts[toolbarModeComboBox.indexOfSelectedItem].key
        }
        let contextPickerPanel = NSStackView(views: [toolbarModeLabel, toolbarModeComboBox])
        contextPickerPanel.spacing = 12

        let searchBox = NSSearchField()
        searchBox.placeholderString = "Search".getLocalizedResource()
        searchBox.sendsSearchStringImmediately = true
        bindings.onAction(searchBox) { [weak searchBox] in vm.searchQuery = searchBox?.stringValue ?? "" }

        let treeColumn = NSTableColumn(identifier: .init("Name"))
        availableToolbarItemsTree.addTableColumn(treeColumn)
        availableToolbarItemsTree.outlineTableColumn = treeColumn
        availableToolbarItemsTree.headerView = nil
        availableToolbarItemsTree.style = .plain
        availableToolbarItemsTree.backgroundColor = .clear
        availableToolbarItemsTree.dataSource = self
        availableToolbarItemsTree.delegate = self
        availableToolbarItemsTree.setDraggingSourceOperationMask(.copy, forLocal: true)
        availableToolbarItemsTree.target = self
        availableToolbarItemsTree.action = #selector(availableToolbarItemsTreeItemInvoked)
        availableToolbarItemsTree.doubleAction = #selector(availableToolbarItemsTreeDoubleClicked)
        availableToolbarItemsTree.setAccessibilityLabel("AvailableToolbarItems".getLocalizedResource())

        let columns: [(String, String, CGFloat?)] = [("Action", "Action", nil), ("Icon", "Icon", 48), ("Label", "Label", 48), ("Remove", "", 48)]
        for (id, header, width) in columns {
            let column = NSTableColumn(identifier: .init(id))
            column.title = header.isEmpty ? "" : header.getLocalizedResource()
            if let width {
                column.width = width
                column.minWidth = width
                column.maxWidth = width
                column.headerCell.alignment = .center
            }
            toolbarItemsList.addTableColumn(column)
        }
        toolbarItemsList.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        toolbarItemsList.rowHeight = 40
        toolbarItemsList.gridStyleMask = .solidHorizontalGridLineMask
        toolbarItemsList.selectionHighlightStyle = .none
        toolbarItemsList.allowsColumnReordering = false
        toolbarItemsList.dataSource = self
        toolbarItemsList.delegate = self
        toolbarItemsList.registerForDraggedTypes([Self.availableItemType, Self.addedRowType])
        toolbarItemsList.setDraggingSourceOperationMask(.move, forLocal: true)
        toolbarItemsList.setAccessibilityLabel("AddedToolbarItems".getLocalizedResource())

        let available = NSStackView(views: [Self.header("AvailableToolbarItems"), searchBox, Self.box(availableToolbarItemsTree)])
        let added = NSStackView(views: [Self.header("AddedToolbarItems"), Self.box(toolbarItemsList)])
        for column in [available, added] {
            column.orientation = .vertical
            column.alignment = .leading
            column.spacing = 8
            for view in column.arrangedSubviews { view.widthAnchor.constraint(equalTo: column.widthAnchor).isActive = true }
            column.arrangedSubviews.last?.setContentHuggingPriority(.init(1), for: .vertical)
        }
        available.widthAnchor.constraint(equalToConstant: 240).isActive = true
        let lists = NSStackView(views: [available, added])
        lists.spacing = 12
        lists.alignment = .top
        added.widthAnchor.constraint(equalTo: lists.widthAnchor, constant: -252).isActive = true
        for view in lists.arrangedSubviews { view.heightAnchor.constraint(equalTo: lists.heightAnchor).isActive = true }

        let reset = NSButton(title: "ResetDefaults".getLocalizedResource(), target: nil, action: nil)
        bindings.onAction(reset) { vm.resetToolbar() }
        let save = NSButton(title: "Save".getLocalizedResource(), target: nil, action: nil)
        save.bezelColor = .controlAccentColor
        bindings.onAction(save) { vm.saveToolbar() }
        bindings.observe { [weak save] in save?.isEnabled = vm.hasToolbarChanges }
        let cancel = NSButton(title: "Cancel".getLocalizedResource(), target: nil, action: nil)
        cancel.keyEquivalent = "\u{1b}"
        bindings.onAction(cancel) { vm.cancelToolbar() }
        for button in [save, cancel] { button.widthAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let actions = NSStackView(views: [reset, spacer, save, cancel])
        actions.spacing = 8
        actions.setCustomSpacing(12, after: reset)

        // The toolbar control draws its own card, so the preview needs no border of its own.
        previewCommandBar.backgroundBrush = Ioc.default.getRequiredService(IResourcesService.self).customColor(for: "App.Theme.Toolbar.BackgroundBrush")
        previewCommandBar.borderBrush = App.brush("CardStrokeColorDefaultBrush")
        let grid = NSStackView(views: [title, contextPickerPanel, lists, previewCommandBar, actions])
        grid.orientation = .vertical
        grid.alignment = .leading
        grid.spacing = 0
        grid.edgeInsets = .init(top: 0, left: 16, bottom: 12, right: 16)
        for view in grid.arrangedSubviews { view.widthAnchor.constraint(equalTo: grid.widthAnchor, constant: -32).isActive = true }
        title.heightAnchor.constraint(equalToConstant: 36).isActive = true
        grid.setCustomSpacing(12, after: contextPickerPanel)
        grid.setCustomSpacing(24, after: title)
        grid.setCustomSpacing(12, after: lists)
        grid.setCustomSpacing(12, after: previewCommandBar)
        lists.setContentHuggingPriority(.init(1), for: .vertical)
        fill(with: grid)

        vm.propertyChanged.sink { [weak self] key in
            guard let self else { return }
            if key == "ToolbarItems" {
                availableToolbarItemsTree.reloadData()
                toolbarItemsList.reloadData()
            }
            bindings.refresh()
        }.store(in: &subscriptions)
        vm.previewChanged.sink { [weak self] in self?.rebuildPreview() }.store(in: &subscriptions)
        rebuildPreview()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private static func header(_ key: String) -> NSTextField {
        let label = NSTextField(labelWithString: key.getLocalizedResource())
        label.font = .systemFont(ofSize: 12, weight: .semibold)
        label.textColor = .tertiaryLabelColor
        return label
    }

    private static func box(_ list: NSView) -> NSView {
        let scroll = NSScrollView()
        scroll.documentView = list
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderColor = App.brush("CardStrokeColorDefaultBrush")
        box.fillColor = App.brush("LayerFillColorDefaultBrush")
        box.contentViewMargins = .init(width: 0, height: 4)
        box.contentView = scroll
        return box
    }

    private func rebuildPreview() {
        let items = viewModel.isSelectedContextAlwaysVisible ? viewModel.alwaysVisibleToolbarItems : viewModel.toolbarItems
        // The preview shows the buttons without running their commands.
        previewCommandBar.items = items.compactMap { toolbarViewModel.item(for: $0.toSettingsEntry(), execute: { _, _ in }) }
    }

    @objc private func availableToolbarItemsTreeItemInvoked() {
        let item = availableToolbarItemsTree.item(atRow: availableToolbarItemsTree.clickedRow) as? ToolbarAvailableTreeItem
        guard let item, !item.children.isEmpty else { return }
        if availableToolbarItemsTree.isItemExpanded(item) { availableToolbarItemsTree.collapseItem(item) }
        else { availableToolbarItemsTree.expandItem(item) }
    }

    @objc private func availableToolbarItemsTreeDoubleClicked() {
        let item = availableToolbarItemsTree.item(atRow: availableToolbarItemsTree.clickedRow) as? ToolbarAvailableTreeItem
        guard let toolbarItem = item?.toolbarItem else { return }
        viewModel.insertAvailableToolbarItemAt(toolbarItem, viewModel.toolbarItems.count)
    }

    // MARK: Available items

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? ToolbarAvailableTreeItem)?.children.count ?? viewModel.availableToolbarTreeItems.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        (item as? ToolbarAvailableTreeItem)?.children[index] ?? viewModel.availableToolbarTreeItems[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !((item as? ToolbarAvailableTreeItem)?.children.isEmpty ?? true)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let text = NSTextField(labelWithString: (item as? ToolbarAvailableTreeItem)?.displayName ?? "")
        text.lineBreakMode = .byTruncatingTail
        let cell = NSTableCellView()
        cell.textField = text
        cell.addSubview(text)
        text.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor), text.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        guard let toolbarItem = (item as? ToolbarAvailableTreeItem)?.toolbarItem else { return nil }
        draggedAvailableItem = toolbarItem
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(toolbarItem.commandCode, forType: Self.availableItemType)
        return pasteboardItem
    }

    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint,
                     operation: NSDragOperation) {
        draggedAvailableItem = nil
    }

    // MARK: Added items

    func numberOfRows(in tableView: NSTableView) -> Int { viewModel.toolbarItems.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = viewModel.toolbarItems[row]
        let vm = viewModel
        switch tableColumn?.identifier.rawValue {
        case "Action":
            let gripper = NSImageView(image: NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil) ?? NSImage())
            gripper.contentTintColor = .secondaryLabelColor
            let text = NSTextField(labelWithString: item.extendedDisplayNameWithGroupSuffix)
            text.lineBreakMode = .byTruncatingTail
            text.toolTip = item.extendedDisplayNameWithGroupSuffix
            text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let stack = NSStackView(views: [gripper, text])
            stack.spacing = 8
            stack.edgeInsets = .init(top: 0, left: 4, bottom: 0, right: 8)
            return stack
        case "Icon":
            let box = checkBox("ShowToolbarIconOnly", item.showIcon) { item.showIcon = $0 }
            box.isEnabled = item.hasIcon
            box.isHidden = item.isSeparator
            return centered(box)
        case "Label":
            let box = checkBox("ShowToolbarLabels", item.showLabel) { item.showLabel = $0 }
            box.isHidden = item.isSeparator
            return centered(box)
        default:
            let remove = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Remove".getLocalizedResource()) ?? NSImage(),
                                  target: nil, action: nil)
            remove.bezelStyle = .accessoryBarAction
            remove.isBordered = false
            remove.toolTip = "Remove".getLocalizedResource()
            bindings.onAction(remove) { vm.removeToolbarItem(item) }
            return centered(remove)
        }
    }

    private func checkBox(_ label: String, _ isChecked: Bool, _ onChange: @escaping (Bool) -> Void) -> NSButton {
        let box = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        box.state = isChecked ? .on : .off
        box.setAccessibilityLabel(label.getLocalizedResource())
        box.toolTip = label.getLocalizedResource()
        bindings.onAction(box) { [weak box, weak viewModel] in
            guard let box else { return }
            onChange(box.state == .on)
            viewModel?.trackAndNotify()
        }
        return box
    }

    private func centered(_ view: NSView) -> NSView {
        let host = NSView()
        host.addSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.centerXAnchor.constraint(equalTo: host.centerXAnchor), view.centerYAnchor.constraint(equalTo: host.centerYAnchor)
        ])
        return host
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(String(row), forType: Self.addedRowType)
        return pasteboardItem
    }

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        tableView.setDropRow(row, dropOperation: .above)
        if info.draggingPasteboard.string(forType: Self.addedRowType) != nil { return .move }
        return draggedAvailableItem == nil ? [] : .copy
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        if let source = info.draggingPasteboard.string(forType: Self.addedRowType).flatMap(Int.init) {
            viewModel.moveToolbarItem(from: source, to: row)
            return true
        }
        guard let item = draggedAvailableItem else { return false }
        viewModel.insertAvailableToolbarItemAt(item, row)
        draggedAvailableItem = nil
        return true
    }
}
