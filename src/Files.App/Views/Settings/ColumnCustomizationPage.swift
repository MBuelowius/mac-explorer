// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine

// Lets the user choose the columns of DetailsLayoutPage from a grouped list.
@MainActor
final class ColumnCustomizationPage: NSView, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private static let shownColumnType = NSPasteboard.PasteboardType("local.mac-explorer.shown-column")

    let viewModel: ColumnCustomizationViewModel
    private let bindings = SettingsBindings()
    private let columnsList = KeyTableView()
    private let shownColumnsList = KeyTableView()
    private let preview = NSStackView()
    private var subscription: AnyCancellable?

    init(_ viewModel: ColumnCustomizationViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)

        let description = NSTextField(wrappingLabelWithString: viewModel.description ?? "")
        description.textColor = App.brush("TextFillColorSecondaryBrush")
        description.isHidden = !viewModel.hasDescription

        let search = NSSearchField()
        search.placeholderString = "SearchColumns".getLocalizedResource()
        search.setAccessibilityLabel("SearchColumns".getLocalizedResource())
        search.delegate = self

        columnsList.addTableColumn(NSTableColumn(identifier: .init("Column")))
        columnsList.headerView = nil
        columnsList.rowHeight = 36
        columnsList.target = self
        columnsList.action = #selector(columnsListItemClick)
        columnsList.onKeyDown = { [weak self] in self?.columnsListKeyDown($0) ?? false }

        // Column, Sorting and an unlabeled remove column, as upstream's list header.
        for (id, title, width) in [("Column", "Column", 0.0), ("Sorting", "Sorting", 96), ("Remove", "", 48)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title.isEmpty ? "" : title.getLocalizedResource()
            if width > 0 {
                column.width = width
                column.minWidth = width
                column.maxWidth = width
            }
            column.resizingMask = width > 0 ? [] : [.autoresizingMask]
            shownColumnsList.addTableColumn(column)
        }
        shownColumnsList.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        shownColumnsList.allowsColumnReordering = false
        shownColumnsList.rowHeight = 40
        shownColumnsList.gridStyleMask = .solidHorizontalGridLineMask
        shownColumnsList.registerForDraggedTypes([Self.shownColumnType])
        shownColumnsList.onKeyDown = { [weak self] in self?.shownColumnsListKeyDown($0) ?? false }
        for table in [columnsList, shownColumnsList] {
            table.style = .plain
            table.backgroundColor = .clear
            table.dataSource = self
            table.delegate = self
        }

        let columnsGrid = NSStackView(views: [Self.card(columnsList), Self.card(shownColumnsList)])
        columnsGrid.spacing = 12
        columnsGrid.alignment = .top
        columnsGrid.distribution = .fill
        columnsGrid.arrangedSubviews[0].widthAnchor.constraint(equalToConstant: 280).isActive = true
        for view in columnsGrid.arrangedSubviews { view.heightAnchor.constraint(equalTo: columnsGrid.heightAnchor).isActive = true }

        preview.spacing = 0
        let previewScroller = NSScrollView()
        previewScroller.drawsBackground = false
        previewScroller.hasHorizontalScroller = true
        previewScroller.autohidesScrollers = true
        let previewDocument = NSView()
        previewDocument.translatesAutoresizingMaskIntoConstraints = false
        previewScroller.documentView = previewDocument
        previewDocument.addSubview(preview)
        preview.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            preview.centerXAnchor.constraint(equalTo: previewDocument.centerXAnchor),
            preview.topAnchor.constraint(equalTo: previewDocument.topAnchor),
            preview.bottomAnchor.constraint(equalTo: previewDocument.bottomAnchor),
            previewDocument.widthAnchor.constraint(greaterThanOrEqualTo: preview.widthAnchor),
            previewDocument.widthAnchor.constraint(greaterThanOrEqualTo: previewScroller.contentView.widthAnchor),
            previewDocument.heightAnchor.constraint(equalTo: previewScroller.contentView.heightAnchor),
            previewScroller.heightAnchor.constraint(equalToConstant: 32)
        ])
        let previewCard = Self.card(previewScroller, insets: .init(top: 8, left: 12, bottom: 8, right: 12))

        let resetDefaults = NSButton(title: "ResetDefaults".getLocalizedResource(), target: nil, action: nil)
        bindings.onAction(resetDefaults) { viewModel.restoreDefaults() }
        let save = NSButton(title: "Save".getLocalizedResource(), target: nil, action: nil)
        save.keyEquivalent = "\r"
        bindings.onAction(save) { viewModel.save() }
        let cancel = NSButton(title: "Cancel".getLocalizedResource(), target: nil, action: nil)
        cancel.keyEquivalent = "\u{1b}"
        bindings.onAction(cancel) { viewModel.cancel() }
        let spacer = NSView()
        spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let actions = NSStackView(views: [resetDefaults, spacer, save, cancel])
        actions.spacing = 8

        let stack = NSStackView(views: [description, search, columnsGrid, previewCard, actions])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.setCustomSpacing(12, after: description)
        stack.edgeInsets = .init(top: 12, left: 16, bottom: 12, right: 16)
        for view in stack.arrangedSubviews { view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -32).isActive = true }
        columnsGrid.setContentHuggingPriority(.init(1), for: .vertical)
        fill(with: stack)

        subscription = viewModel.propertyChanged.sink { [weak self] _ in self?.reload() }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // The bordered LayerFillColorDefaultBrush panes, with 8pt corners.
    private static func card(_ content: NSView, insets: NSEdgeInsets = .init(top: 4, left: 4, bottom: 4, right: 4)) -> NSView {
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderWidth = 1
        box.borderColor = App.brush("CardStrokeColorDefaultBrush")
        box.fillColor = App.brush("LayerFillColorDefaultBrush")
        box.contentViewMargins = .zero
        if let table = content as? NSTableView {
            let scroller = NSScrollView()
            scroller.documentView = table
            scroller.drawsBackground = false
            scroller.hasVerticalScroller = true
            scroller.autohidesScrollers = true
            box.contentView?.fill(with: scroller, insets: insets)
        } else {
            box.contentView?.fill(with: content, insets: insets)
        }
        return box
    }

    private func reload() {
        let selected = columnsList.selectedRow >= 0 && columnsList.selectedRow < columnsList.numberOfRows
            ? (columnsList.view(atColumn: 0, row: columnsList.selectedRow, makeIfNecessary: false) as? ItemCell)?.item : nil
        columnsList.reloadData()
        if let selected, let row = viewModel.items.firstIndex(where: { $0 === selected }) {
            columnsList.selectRowIndexes([row], byExtendingSelection: false)
        }
        shownColumnsList.reloadData()

        preview.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for column in viewModel.shownColumns {
            let label = NSTextField(labelWithString: column.displayName)
            let cell = NSView()
            cell.fill(with: label, insets: .init(top: 0, left: 12, bottom: 0, right: 12))
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor).isActive = true
            let divider = FillView(brush: "DividerStrokeColorDefaultBrush")
            divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
            preview.addArrangedSubview(cell)
            preview.addArrangedSubview(divider)
            for view in [cell, divider] { view.heightAnchor.constraint(equalToConstant: 32).isActive = true }
        }
    }

    // MARK: Table data

    func numberOfRows(in tableView: NSTableView) -> Int {
        tableView === columnsList ? viewModel.items.count : viewModel.shownColumns.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if tableView === columnsList { return itemCell(viewModel.items[row]) }
        let item = viewModel.shownColumns[row]
        switch tableColumn?.identifier.rawValue {
        case "Sorting":
            let sorting = NSSegmentedControl(images: [
                NSImage(systemSymbolName: "arrow.up", accessibilityDescription: "SortItemsAscending".getLocalizedResource()) ?? NSImage(),
                NSImage(systemSymbolName: "arrow.down", accessibilityDescription: "SortItemsDescending".getLocalizedResource()) ?? NSImage()
            ], trackingMode: .selectOne, target: nil, action: nil)
            sorting.setToolTip("SortItemsAscending".getLocalizedResource(), forSegment: 0)
            sorting.setToolTip("SortItemsDescending".getLocalizedResource(), forSegment: 1)
            sorting.setAccessibilityLabel("Sorting".getLocalizedResource())
            sorting.selectedSegment = item.sortDirectionIndex
            // macOS: only built-in columns sort here, so a column without a sort option can't be chosen.
            sorting.isEnabled = DetailsLayoutColumnDefinitions.get(item.id)?.sortOption != nil
            bindings.onAction(sorting) { [weak sorting] in if let sorting { item.sortDirectionIndex = sorting.selectedSegment } }
            return centered(sorting)
        case "Remove":
            let remove = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: "Remove".getLocalizedResource()) ?? NSImage(),
                                  target: nil, action: nil)
            remove.isBordered = false
            remove.toolTip = "Remove".getLocalizedResource()
            remove.isHidden = !item.isRemovable
            bindings.onAction(remove) { [weak self] in self?.viewModel.remove(item) }
            return centered(remove)
        default:
            let grip = NSImageView(image: NSImage(systemSymbolName: "line.3.horizontal", accessibilityDescription: nil) ?? NSImage())
            grip.contentTintColor = .tertiaryLabelColor
            let name = NSTextField(labelWithString: item.displayName)
            name.lineBreakMode = .byTruncatingTail
            name.toolTip = item.displayName
            name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let row = NSStackView(views: [grip, name])
            row.spacing = 8
            return centered(row, leading: 8)
        }
    }

    private func itemCell(_ item: ColumnPickerItem) -> NSView {
        let cell = ItemCell()
        cell.item = item
        let content: NSView
        if item.isGroup {
            let chevron = NSImageView(image: NSImage(systemSymbolName: item.isExpanded ? "chevron.down" : "chevron.right",
                                                     accessibilityDescription: nil) ?? NSImage())
            chevron.symbolConfiguration = .init(pointSize: 10, weight: .regular)
            chevron.contentTintColor = .secondaryLabelColor
            chevron.widthAnchor.constraint(equalToConstant: 20).isActive = true
            let name = NSTextField(labelWithString: item.displayName)
            name.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
            let row = NSStackView(views: [chevron, name])
            row.spacing = 8
            cell.setAccessibilityExpanded(item.isExpanded)
            content = row
        } else {
            let check = NSButton(checkboxWithTitle: item.displayName, target: nil, action: nil)
            check.state = item.isChecked ? .on : .off
            check.isEnabled = item.isEnabled
            check.toolTip = item.displayName
            check.lineBreakMode = .byTruncatingTail
            check.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            bindings.onAction(check) { [weak self] in self?.viewModel.toggle(item) }
            content = check
        }
        cell.addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: item.isGroup ? 8 : 36),
            content.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -8),
            content.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    private func centered(_ view: NSView, leading: CGFloat? = nil) -> NSView {
        let cell = NSView()
        cell.addSubview(view)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.centerYAnchor.constraint(equalTo: cell.centerYAnchor).isActive = true
        if let leading {
            view.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: leading).isActive = true
            view.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -8).isActive = true
        } else {
            view.centerXAnchor.constraint(equalTo: cell.centerXAnchor).isActive = true
        }
        return cell
    }

    func controlTextDidChange(_ obj: Notification) {
        if let field = obj.object as? NSSearchField { viewModel.searchQuery = field.stringValue }
    }

    // MARK: Columns list

    @objc private func columnsListItemClick() {
        let row = columnsList.clickedRow
        if row >= 0, viewModel.items[row].isGroup { viewModel.activate(viewModel.items[row]) }
    }

    private func columnsListKeyDown(_ event: NSEvent) -> Bool {
        let row = columnsList.selectedRow
        guard row >= 0 else { return false }
        let item = viewModel.items[row]
        switch Int(event.keyCode) {
        case 124 where item.isGroup && !item.isExpanded, 123 where item.isGroup && item.isExpanded:
            viewModel.toggleExpanded(item)
        case 123 where item.isColumn:
            if let group = item.group, let index = viewModel.items.firstIndex(where: { $0 === group }) {
                columnsList.selectRowIndexes([index], byExtendingSelection: false)
                columnsList.scrollRowToVisible(index)
            }
        case 36, 49:
            viewModel.activate(item)
        default:
            return false
        }
        return true
    }

    // MARK: Shown columns reordering

    private func shownColumnsListKeyDown(_ event: NSEvent) -> Bool {
        let row = shownColumnsList.selectedRow
        let offset = switch Int(event.keyCode) { case 126: -1; case 125: 1; default: 0 }
        guard row >= 0, offset != 0, event.modifierFlags.contains(.option) else { return false }
        let item = viewModel.shownColumns[row]
        viewModel.move(item, offset)
        if let index = viewModel.shownColumns.firstIndex(where: { $0 === item }) {
            shownColumnsList.selectRowIndexes([index], byExtendingSelection: false)
        }
        return true
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        guard tableView === shownColumnsList else { return nil }
        let item = NSPasteboardItem()
        item.setString(String(row), forType: Self.shownColumnType)
        return item
    }

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        guard tableView === shownColumnsList, info.draggingSource as? NSTableView === shownColumnsList else { return [] }
        tableView.setDropRow(row, dropOperation: .above)
        return .move
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard let source = info.draggingPasteboard.string(forType: Self.shownColumnType).flatMap(Int.init) else { return false }
        viewModel.move(viewModel.shownColumns[source], row > source ? row - source - 1 : row - source)
        return true
    }
}

@MainActor
private final class ItemCell: NSTableCellView {
    var item: ColumnPickerItem?
}

// Hands key presses to the page first, for the list keyboard handling upstream does in KeyDown.
@MainActor
private final class KeyTableView: NSTableView {
    var onKeyDown: ((NSEvent) -> Bool)?

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) != true { super.keyDown(with: event) }
    }
}
