// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

// macOS: WinUI Details ListView and row panel -> an NSTableView with individually resizable columns.
@MainActor
final class DetailsLayoutPage: BaseGroupableLayoutPage {
    private typealias IDs = DetailsLayoutColumnIds
    private var settings: any ILayoutSettingsService { commandsViewModel.layoutSettings }
    private var settingsChanges: AnyCancellable?
    private var isConfiguringColumns = false
    private var configuredForGit = false
    private var zoomSize = DetailsViewSizeKind.small.rawValue

    override var rowHeight: CGFloat { LayoutSizeKindHelper.rowHeight(zoomSize) }
    // Details shows sync status in its own column, as upstream does.
    override var showsSyncStatusBadge: Bool { false }
    override var itemIconSize: CGFloat { LayoutSizeKindHelper.getIconSize(.details, size: zoomSize) }

    override init(_ arguments: BaseShellPage.NavigationArguments) {
        super.init(arguments)
        zoomSize = folderViewSettings.size(.details)
        // macOS: the table's own 28 pt header height in place of WinUI's 40 pt DataGrid header.
        let header = DataGridHeader(frame: table.headerView?.frame ?? .zero)
        header.page = self
        table.allowsColumnReordering = true
        table.allowsColumnResizing = true
        table.columnAutoresizingStyle = .noColumnAutoresizing
        scrollView.hasHorizontalScroller = true
        installTable(header: header)
        configureColumns()
        settingsChanges = folderViewSettings.changes(matching: DetailsPresentation.usesSetting, read: \.detailsPresentation)
            .sink { [weak self] presentation in
                guard let self, !isConfiguringColumns else { return }
                zoomSize = presentation.zoom
                configureColumns(presentation.columns)
                reloadItems()
            }
        reloadItems()
    }

    private static func applies(_ definition: DetailsLayoutColumnDefinition, pageType: ContentPageTypes, isGit: Bool) -> Bool {
        if definition.isGitColumn { return isGit && pageType != .searchResults }
        switch definition.id {
        case IDs.path: return pageType == .searchResults
        case IDs.originalPath, IDs.dateDeleted: return pageType == .recycleBin
        case IDs.status: return pageType == .cloudDrive
        default: return true
        }
    }

    static func columnDefinitions(
        columns: FolderColumnPreferences, pageType: ContentPageTypes, isGit: Bool = false
    ) -> [DetailsLayoutColumnDefinition] {
        let order = DetailsLayoutColumnOrder(savedOrder: columns.order ?? [], propertyColumnIds: [])
        return order.ids.compactMap(DetailsLayoutColumnDefinitions.get).filter {
            applies($0, pageType: pageType, isGit: isGit) &&
                columns.isVisible($0)
        }
    }

    private func configureColumns(_ columns: FolderColumnPreferences? = nil) {
        guard let shell = associatedInstance else { return }
        let columns = columns ?? folderViewSettings.columns
        isConfiguringColumns = true
        defer { isConfiguringColumns = false }
        table.tableColumns.forEach(table.removeTableColumn)
        configuredForGit = shell.isGitRepository
        for definition in Self.columnDefinitions(columns: columns, pageType: shell.pageType, isGit: shell.isGitRepository) {
            let id = definition.id
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(id))
            column.headerCell = DataGridHeaderCell(textCell: DetailsLayoutColumnDefinitions.getHeader(id))
            let savedWidth = columns.widths[id]
            let width = id == IDs.icon ? max(itemIconSize, 18) + 4 : savedWidth ?? definition.defaultWidth
            column.minWidth = definition.isResizable ? definition.minWidth : width
            column.maxWidth = definition.isResizable ? definition.maxWidth : width
            column.width = min(max(width, column.minWidth), column.maxWidth)
            column.resizingMask = definition.isResizable ? [.userResizingMask] : []
            table.addTableColumn(column)
        }
        updateSortIndicator()
    }

    private func saveWidths(_ widths: [String: Double]) {
        guard !isConfiguringColumns, !widths.isEmpty else { return }
        isConfiguringColumns = true
        defer { isConfiguringColumns = false }
        folderViewSettings.setColumns(.init(widths: widths))
    }

    private var availableColumns: [DetailsLayoutColumnDefinition] {
        guard let shell = associatedInstance else { return [] }
        return DetailsLayoutColumnDefinitions.builtIn.filter {
            !DetailsLayoutColumnOrder.isRequired($0.id) && Self.applies($0, pageType: shell.pageType, isGit: shell.isGitRepository)
        }
    }

    private func cellText(_ definition: DetailsLayoutColumnDefinition, item: ListedItem) -> String {
        switch definition.id {
        case IDs.name: item.name ?? ""
        case IDs.size: item.sizeText ?? ""
        case IDs.tag: item.fileTagsUI?.compactMap(\.name).joined(separator: ", ") ?? ""
        default: definition.getText?(item) ?? ""
        }
    }

    override func tableCell(for item: ListedItem, column: NSTableColumn?) -> NSView? {
        guard let definition = DetailsLayoutColumnDefinitions.get(column?.identifier.rawValue) else { return nil }
        let cell = NSTableCellView()
        if definition.id == IDs.icon {
            guard let icon = fileIcon(item) else { return nil }
            let selectionIcon = selectionIcon(for: item, icon: icon)
            cell.addSubview(selectionIcon)
            selectionIcon.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                selectionIcon.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                selectionIcon.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        } else if definition.id == IDs.status {
            guard let glyph = item.syncStatusUI.glyph else { return cell }
            let status = NSImageView(image: NSImage(systemSymbolName: glyph, accessibilityDescription: item.syncStatusUI.syncStatusString) ?? NSImage())
            status.contentTintColor = .secondaryLabelColor
            status.toolTip = item.syncStatusUI.syncStatusString
            cell.addSubview(status)
            status.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                status.centerXAnchor.constraint(equalTo: cell.centerXAnchor),
                status.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
        } else {
            let label = fileLabel(cellText(definition, item: item), tooltip: definition.getToolTip?(item))
            // macOS: as in Finder's list view, only the name is primary text; the other columns are secondary.
            if definition.id == IDs.name { label.identifier = Self.itemNameIdentifier } else { label.textColor = .secondaryLabelColor }
            if definition.id == IDs.tag, let tags = item.fileTagsUI { label.attributedStringValue = tagText(tags) }
            cell.addSubview(label)
            label.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                // The label's text container adds 2 pt before the first glyph.
                label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: DataGridHeaderCell.textInset - 2),
                label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -12),
                label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            cell.textField = label
        }
        return cell
    }

    // macOS: WinUI tag pills -> a coloured dot before each name, like Finder's tag column.
    private func tagText(_ tags: [TagViewModel]) -> NSAttributedString {
        let text = NSMutableAttributedString()
        for tag in tags {
            if text.length > 0 { text.append(NSAttributedString(string: "  ")) }
            text.append(NSAttributedString(string: "\u{25CF} ", attributes: [.foregroundColor: tag.displayColor]))
            text.append(NSAttributedString(string: tag.name ?? "", attributes: [.foregroundColor: NSColor.labelColor]))
        }
        text.addAttribute(.font, value: fileFont(.systemFont(ofSize: NSFont.systemFontSize)), range: NSRange(location: 0, length: text.length))
        return text
    }

    override func reloadItems() {
        // Whether the git columns apply is known only once the listing has found the repository.
        if let shell = associatedInstance, shell.isGitRepository != configuredForGit { configureColumns() }
        super.reloadItems()
        updateSortIndicator()
        if settings.autoSizeColumnsInDetailsLayout, associatedInstance?.hasItem == true { autoFitColumns() }
    }

    private func updateSortIndicator() {
        guard let shell = associatedInstance else { return }
        for column in table.tableColumns {
            let sorted = DetailsLayoutColumnDefinitions.get(column.identifier.rawValue)?.sortOption == shell.sortOption
            // macOS: WinUI sort glyphs -> the header's native sort indicators.
            let indicator = shell.sortDirection == .ascending ? "NSAscendingSortIndicator" : "NSDescendingSortIndicator"
            table.setIndicatorImage(sorted ? NSImage(named: indicator) : nil, in: column)
        }
    }

    @objc func tableView(_ tableView: NSTableView, didClick tableColumn: NSTableColumn) {
        guard let shell = associatedInstance,
              let option = DetailsLayoutColumnDefinitions.get(tableColumn.identifier.rawValue)?.sortOption else { return }
        if option == shell.sortOption {
            shell.sortDirection = shell.sortDirection == .ascending ? .descending : .ascending
        } else {
            shell.sortOption = option
            shell.sortDirection = .ascending
        }
    }

    @objc func tableViewColumnDidResize(_ notification: Notification) {
        guard let column = notification.userInfo?["NSTableColumn"] as? NSTableColumn,
              column.resizingMask.contains(.userResizingMask) else { return }
        saveWidths([column.identifier.rawValue: column.width])
    }

    @objc func tableView(_ tableView: NSTableView, shouldReorderColumn columnIndex: Int, toColumn newColumnIndex: Int) -> Bool {
        columnIndex > 0 && newColumnIndex > 0
    }

    @objc func tableViewColumnDidMove(_ notification: Notification) {
        guard !isConfiguringColumns else { return }
        isConfiguringColumns = true
        defer { isConfiguringColumns = false }
        let visible = table.tableColumns.map { $0.identifier.rawValue }
        folderViewSettings.setColumns(.init(order: folderViewSettings.columns.reordering(visible)))
    }

    private func fittedWidth(_ column: NSTableColumn) -> CGFloat? {
        guard column.resizingMask.contains(.userResizingMask),
              let definition = DetailsLayoutColumnDefinitions.get(column.identifier.rawValue) else { return nil }
        let attributes: [NSAttributedString.Key: Any] = [.font: fileFont(.systemFont(ofSize: NSFont.systemFontSize))]
        let width = (associatedInstance?.listedItems ?? []).reduce((column.title as NSString).size(withAttributes: attributes).width + 34) { width, item in
            max(width, (cellText(definition, item: item) as NSString).size(withAttributes: attributes).width + 22)
        }
        return min(max(ceil(width), column.minWidth), column.maxWidth)
    }

    func autoFitColumn(_ column: NSTableColumn) {
        fitColumns([column], persist: true)
    }

    func autoFitColumns() {
        fitColumns(table.tableColumns, persist: !settings.autoSizeColumnsInDetailsLayout)
    }

    private func fitColumns(_ columns: [NSTableColumn], persist: Bool) {
        var widths: [String: Double] = [:]
        isConfiguringColumns = true
        for column in columns {
            guard let width = fittedWidth(column) else { continue }
            column.width = width
            widths[column.identifier.rawValue] = width
        }
        isConfiguringColumns = false
        if persist { saveWidths(widths) }
    }

    func columnMenu() -> NSMenu {
        let menu = NSMenu()
        let columns = folderViewSettings.columns
        for definition in availableColumns {
            let item = menu.addItem(withTitle: DetailsLayoutColumnDefinitions.getHeader(definition.id), action: #selector(toggleColumn(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = definition.id
            item.state = columns.isVisible(definition) ? .on : .off
        }
        menu.addItem(.separator())
        let fit = menu.addItem(withTitle: "AutoFitColumns".getLocalizedResource(), action: #selector(fitFromMenu), keyEquivalent: "")
        fit.target = self
        // macOS: the item opens the column chooser window, so its title ends in an ellipsis.
        let customize = menu.addItem(withTitle: "CustomizeColumns".getLocalizedResource() + "\u{2026}", action: #selector(customizeColumns), keyEquivalent: "")
        customize.target = self
        return menu
    }

    @objc private func toggleColumn(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, let definition = DetailsLayoutColumnDefinitions.get(id) else { return }
        folderViewSettings.setColumns(.init(visibility: [id: !folderViewSettings.columns.isVisible(definition)]))
    }

    @objc private func fitFromMenu() { autoFitColumns() }

    // Opens the window that chooses the shown columns.
    @objc func customizeColumns() {
        guard let shell = associatedInstance else { return }
        let available = availableColumns.map(\.id)
        let shown = table.tableColumns.map(\.identifier.rawValue)
        let defaultColumns = DetailsLayoutColumnOrder.default.ids.filter { id in
            DetailsLayoutColumnOrder.isRequired(id) || available.contains(id) && DetailsLayoutColumnDefinitions.get(id)?.isVisibleByDefault == true
        }
        let viewModel = ColumnCustomizationViewModel(
            shownColumns: shown, availableColumns: available, defaultColumns: defaultColumns,
            getDisplayName: DetailsLayoutColumnDefinitions.getHeader,
            sortColumnId: ColumnCustomizationViewModel.getSortColumnId(shell.sortOption), sortDirection: shell.sortDirection,
            title: "CustomizeColumns".getLocalizedResource(), description: "CustomizeColumnsDescription".getLocalizedResource())
        viewModel.saved = { [weak self] result in self?.applyCustomization(result) }
        ColumnCustomizationWindow.show(viewModel)
    }

    private func applyCustomization(_ result: ColumnCustomizationResult) {
        guard let shell = associatedInstance, shell.itemDisplayFrame.subviews.first === self else { return }
        let columns = folderViewSettings.columns
        let visibility = Dictionary(uniqueKeysWithValues: availableColumns.compactMap { definition -> (String, Bool)? in
            let visible = result.columns.contains(definition.id)
            return visible != columns.isVisible(definition) ? (definition.id, visible) : nil
        })
        let prior = DetailsLayoutColumnOrder(savedOrder: columns.order ?? [], propertyColumnIds: []).ids
        let reordered = columns.reordering(result.columns)
        folderViewSettings.setColumns(.init(order: reordered != prior ? reordered : nil, visibility: visibility))
        if let id = result.sortColumnId, let option = DetailsLayoutColumnDefinitions.get(id)?.sortOption {
            shell.sortOption = option
            shell.sortDirection = result.sortDirection
        }
    }
}

@MainActor
final class DetailsLayoutPageCommandService: DetailsLayoutPageCommands {
    func autoFitColumns(_ page: any IShellPage) async throws {
        detailsPage(page)?.autoFitColumns()
    }

    func customizeColumnsAsync(_ page: any IShellPage) async throws {
        detailsPage(page)?.customizeColumns()
    }

    private func detailsPage(_ page: any IShellPage) -> DetailsLayoutPage? {
        (page as? BaseShellPage)?.itemDisplayFrame.subviews.first as? DetailsLayoutPage
    }
}
