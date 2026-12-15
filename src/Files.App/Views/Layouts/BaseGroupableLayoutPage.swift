// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class ItemSelectionCheckbox: NSButton {
    var changed: ((Bool) -> Void)?

    init() {
        super.init(frame: .zero)
        setButtonType(.switch)
        title = ""
        controlSize = .small
        target = self
        action = #selector(toggleSelection)
        setAccessibilityLabel("Select item")
        isHidden = true
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 18).isActive = true
        heightAnchor.constraint(equalToConstant: 18).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func update(selected: Bool, visible: Bool, name: String?) {
        state = selected ? .on : .off
        isHidden = !visible
        setAccessibilityLabel("\(selected ? "Deselect" : "Select") \(name ?? "item")")
    }

    @objc private func toggleSelection() { changed?(state == .on) }
}

@MainActor
private final class SelectableItemIcon: NSView {
    private let icon: FileIcon
    private let checkbox = ItemSelectionCheckbox()

    init(_ icon: FileIcon, size: CGFloat, onSelection: @escaping (Bool) -> Void) {
        self.icon = icon
        super.init(frame: .zero)
        addSubview(icon)
        addSubview(checkbox)
        icon.translatesAutoresizingMaskIntoConstraints = false
        let slotSize = max(size, 18)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: slotSize),
            heightAnchor.constraint(equalToConstant: slotSize),
            icon.centerXAnchor.constraint(equalTo: centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            checkbox.centerXAnchor.constraint(equalTo: centerXAnchor),
            checkbox.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        checkbox.changed = onSelection
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func update(selected: Bool, visible: Bool, name: String?) {
        icon.isHidden = visible
        checkbox.update(selected: selected, visible: visible, name: name)
    }
}

@MainActor
class BaseGroupableLayoutPage: BaseLayoutPage, NSTableViewDataSource, NSTableViewDelegate {
    struct Section {
        let title: String?
        var subtitle: String? = nil
        var count: String? = nil
        var countBelow = false
        let items: [ListedItem]

        // macOS: 13 pt headings over 24 pt rows instead of WinUI's 16 pt over 36 pt.
        var headerHeight: CGFloat { countBelow ? 44 : 28 }
    }

    private enum Row {
        case header(Section)
        case item(ListedItem)
    }

    // macOS: WinUI ListViewBase grouping and selection -> native table rows and IndexSet.
    final class TableView: NSTableView {
        weak var page: BaseGroupableLayoutPage?

        override func becomeFirstResponder() -> Bool {
            let accepted = super.becomeFirstResponder()
            if accepted, let shell = page?.associatedInstance { shell.owner?.activate(shell) }
            return accepted
        }

        override func mouseDown(with event: NSEvent) {
            if let shell = page?.associatedInstance {
                shell.owner?.activate(shell)
            }
            let point = convert(event.locationInWindow, from: nil)
            let clicked = row(at: point)
            if let page, page.item(at: clicked) == nil || column(at: point) == -1 {
                page.trackSelection(from: event, in: self) { rectangle in
                    let indexes = rows(in: rectangle)
                    guard indexes.location != NSNotFound else { return [] }
                    return Set((indexes.location..<NSMaxRange(indexes)).compactMap { page.item(at: $0)?.itemPath })
                }
                return
            }
            super.mouseDown(with: event)
            let end = convert(window?.mouseLocationOutsideOfEventStream ?? event.locationInWindow, from: nil)
            if hypot(point.x - end.x, point.y - end.y) < 6 {
                page?.itemClicked(row(at: point), event: event)
            }
        }

        override func menu(for event: NSEvent) -> NSMenu? {
            guard let page else { return nil }
            let row = row(at: convert(event.locationInWindow, from: nil))
            return page.contextMenu(for: page.item(at: row), event: event)
        }

        override func keyDown(with event: NSEvent) {
            if let page, page.handleKeyDown(event) { return }
            super.keyDown(with: event)
        }
    }

    private final class ItemRowView: NSTableRowView {
        private var hovered = false
        weak var page: BaseGroupableLayoutPage?
        var item: ListedItem?
        override func layout() {
            super.layout()
            guard let cell = view(atColumn: 0) as? NSView,
                  let icon = cell.subviews.first(where: { $0 is SelectableItemIcon }) as? SelectableItemIcon else { return }
            let visible = hovered || (isSelected && page?.showsSelectionCheckboxes == true)
            icon.update(selected: isSelected, visible: visible, name: item?.name)
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            for area in trackingAreas where area.owner === self { removeTrackingArea(area) }
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) {
            hovered = true
            if let item { page?.itemEntered(item, modifiers: event.modifierFlags.intersection([.command, .shift, .control, .option])) }
            needsLayout = true
            needsDisplay = true
        }
        override func mouseExited(with event: NSEvent) { hovered = false; page?.itemExited(); needsLayout = true; needsDisplay = true }

        override func drawBackground(in dirtyRect: NSRect) {
            super.drawBackground(in: dirtyRect)
            if hovered && !isSelected {
                // macOS: SubtleFillColorSecondaryBrush has no theme brush; the tertiary card fill is white, invisible on the light file area.
                NSColor.quaternarySystemFill.setFill()
                NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
            }
        }
    }

    private(set) var sections: [Section] = []
    private var rows: [Row] = []
    let table = TableView()
    var isUpdatingSelection = false
    var rowHeight: CGFloat { 32 }
    var itemIconSize: CGFloat { 16 }
    var supportsSelectionCheckboxes: Bool { true }
    var showsSelectionCheckboxes: Bool { commandsViewModel.folders.showCheckboxesWhenSelectingItems }

    func setCheckboxSelection(_ item: ListedItem, selected: Bool) {
        if let page = associatedInstance { page.owner?.activate(page) }
        var items = selectedItems
        if selected, !items.contains(where: { $0.itemPath == item.itemPath }) {
            items.append(item)
        } else if !selected {
            items.removeAll { $0.itemPath == item.itemPath }
        }
        commandsViewModel.setSelection(items)
    }

    func installTable(header: NSTableHeaderView? = nil) {
        table.page = self
        table.headerView = header
        table.backgroundColor = .clear
        table.gridStyleMask = []
        // macOS: upstream's 8 pt ListView padding and inset selection -> the native inset table style.
        table.style = .inset
        table.intercellSpacing = .zero
        table.allowsEmptySelection = true
        table.allowsMultipleSelection = true
        // macOS: a rectangular ring around the file list would sit inside the rounded pane; Finder shows none and
        // marks keyboard focus through the selection's emphasis instead.
        table.focusRingType = .none
        table.dataSource = self
        table.delegate = self
        table.rowHeight = rowHeight
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        table.registerForDraggedTypes([.fileURL])
        scrollView.documentView = table
    }

    override func reloadItems() {
        guard let model = associatedInstance?.shellViewModel else { return }
        sections = model.groups.isEmpty
            ? [Section(title: nil, items: model.listedItems)]
            : model.groups.map {
                Section(title: $0.model.text, subtitle: $0.model.subtext, count: $0.model.countText,
                        countBelow: $0.model.showCountTextBelow, items: $0.items)
            }
        guard scrollView.documentView === table else { return }
        rows = sections.flatMap { section in
            (section.title == nil ? [] : [.header(section)]) + section.items.map(Row.item)
        }
        isUpdatingSelection = true
        let height = rowHeight
        if table.rowHeight != height {
            table.rowHeight = height
            table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<table.numberOfRows))
        }
        table.reloadData()
        isUpdatingSelection = false
        updateSelection()
    }

    override func updateSelection() {
        guard scrollView.documentView === table, !isUpdatingSelection else { return }
        let paths = Set(selectedItems.compactMap(\.itemPath))
        let indexes = IndexSet(rows.indices.filter { item(at: $0)?.itemPath.map(paths.contains) == true })
        if indexes != table.selectedRowIndexes {
            isUpdatingSelection = true
            table.selectRowIndexes(indexes, byExtendingSelection: false)
            if !isDraggingSelection, let row = indexes.first, !table.rows(in: table.visibleRect).contains(row) { table.scrollRowToVisible(row) }
            isUpdatingSelection = false
        }
        refreshSelectionCheckboxes()
    }

    override func refreshSelectionCheckboxes() {
        guard scrollView.documentView === table else { return }
        let visibleRows = table.rows(in: table.visibleRect)
        guard visibleRows.location != NSNotFound else { return }
        for row in visibleRows.location..<NSMaxRange(visibleRows) {
            table.rowView(atRow: row, makeIfNecessary: false)?.needsLayout = true
        }
    }

    func item(at index: Int) -> ListedItem? {
        guard rows.indices.contains(index), case let .item(item) = rows[index] else { return nil }
        return item
    }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { item(at: row) == nil }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { item(at: row) != nil }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        if rows.indices.contains(row), case let .header(section) = rows[row] { return section.headerHeight }
        return rowHeight
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        guard let item = item(at: row) else { return nil }
        let view = ItemRowView()
        view.page = self
        view.item = item
        return view
    }

    func tableView(_ tableView: NSTableView, typeSelectStringFor tableColumn: NSTableColumn?, row: Int) -> String? {
        item(at: row)?.name
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        Self.pasteboardWriter(for: item(at: row))
    }

    func tableView(
        _ tableView: NSTableView, validateDrop info: any NSDraggingInfo,
        proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation
    ) -> NSDragOperation {
        let item = operation == .on ? item(at: row) : nil
        let folder = item.flatMap(dropFolder)
        if folder == nil { tableView.setDropRow(-1, dropOperation: .on) }
        return dropOperation(info, into: folder)
    }

    func tableView(
        _ tableView: NSTableView, acceptDrop info: any NSDraggingInfo,
        row: Int, dropOperation operation: NSTableView.DropOperation
    ) -> Bool {
        acceptDrop(info, into: item(at: row).flatMap(dropFolder))
    }

    static let itemNameIdentifier = NSUserInterfaceItemIdentifier("ItemName")

    func renameLabel(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, field.identifier == Self.itemNameIdentifier { return field }
        for subview in view.subviews {
            if let field = renameLabel(in: subview) { return field }
        }
        return nil
    }

    override func startRename() {
        guard selectedItems.count == 1, let item = selectedItems.first, let row = table.selectedRowIndexes.first else { return }
        table.scrollRowToVisible(row)
        table.layoutSubtreeIfNeeded()
        for column in table.tableColumns.indices {
            if let view = table.view(atColumn: column, row: row, makeIfNecessary: true), let field = renameLabel(in: view) {
                beginRename(item, replacing: field)
                return
            }
        }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdatingSelection else { return }
        commandsViewModel.setSelection(table.selectedRowIndexes.compactMap(item(at:)))
        refreshSelectionCheckboxes()
    }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard rows.indices.contains(row) else { return nil }
        switch rows[row] {
        case let .header(section): return groupHeader(section)
        case let .item(item): return tableCell(for: item, column: column)
        }
    }

    func groupHeader(_ section: Section, leading: CGFloat = rowContentInset) -> NSView {
        let title = fileLabel(section.title ?? "")
        title.font = fileFont(.systemFont(ofSize: NSFont.systemFontSize, weight: .semibold))
        let count = fileLabel(section.count ?? "")
        let secondary = NSColor.secondaryLabelColor
        count.textColor = secondary
        let heading = NSStackView(views: [title])
        heading.alignment = .firstBaseline
        heading.spacing = 8
        if section.countBelow {
            if let subtitle = section.subtitle {
                let field = fileLabel(subtitle)
                field.textColor = secondary
                heading.addArrangedSubview(field)
            }
        } else {
            heading.addArrangedSubview(count)
        }
        let stack = NSStackView(views: section.countBelow ? [heading, count] : [heading])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 0, left: leading, bottom: 4, right: 12)
        return stack
    }

    // Upstream puts the icon 12 pt inside the selection; the inset table style already adds 7 pt.
    static let rowContentInset: CGFloat = 5

    func tableCell(for item: ListedItem, column: NSTableColumn?) -> NSView? {
        guard let icon = fileIcon(item) else { return nil }
        let label = fileLabel(item.name ?? "", tooltip: item.itemTooltipText)
        label.identifier = Self.itemNameIdentifier
        let stack = NSStackView(views: [selectionIcon(for: item, icon: icon), label])
        stack.alignment = .centerY
        stack.spacing = 5
        stack.edgeInsets = NSEdgeInsets(top: 0, left: Self.rowContentInset, bottom: 0, right: 12)
        return stack
    }

    func selectionIcon(for item: ListedItem, icon: FileIcon) -> NSView {
        guard supportsSelectionCheckboxes else { return icon }
        return SelectableItemIcon(icon, size: itemIconSize) { [weak self, weak item] selected in
            guard let self, let item else { return }
            setCheckboxSelection(item, selected: selected)
        }
    }

    var showsSyncStatusBadge: Bool { true }

    func fileIcon(_ item: ListedItem, size: CGFloat? = nil) -> FileIcon? {
        guard let model = associatedInstance?.shellViewModel else { return nil }
        let size = size ?? itemIconSize
        let icon = FileIcon()
        icon.widthAnchor.constraint(equalToConstant: size).isActive = true
        icon.heightAnchor.constraint(equalToConstant: size).isActive = true
        icon.update(item, size: size, model: model, showsSyncStatus: showsSyncStatusBadge)
        return icon
    }

    func fileLabel(_ value: String, tooltip: String? = nil) -> NSTextField {
        let field = NSTextField(labelWithString: value)
        field.font = fileFont(field.font ?? .systemFont(ofSize: NSFont.systemFontSize))
        field.lineBreakMode = .byTruncatingTail
        field.toolTip = tooltip
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func itemClicked(_ row: Int, event: NSEvent) {
        if let item = item(at: row) {
            openOnClick(item, event: event)
        } else if event.clickCount == 2, commandsViewModel.folders.doubleClickToGoUp {
            associatedInstance?.upClick()
        }
    }

    func openOnClick(_ item: ListedItem, event: NSEvent) {
        guard event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty else { return }
        if event.clickCount == 2 || (event.clickCount == 1 && commandsViewModel.singleClickOpens(item)) {
            commandsViewModel.openSelection()
        }
    }

    func handleKeyDown(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
              event.keyCode == 36 || event.keyCode == 76, selectedItems.count == 1 else { return false }
        if associatedInstance?.pageType == .zipFolder {
            commandsViewModel.openSelection()
        } else {
            startRename()
        }
        return true
    }
}
