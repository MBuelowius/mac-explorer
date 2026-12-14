// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine

// Represents a group or a column in ColumnCustomizationPage.
@MainActor
final class ColumnPickerItem {
    let id: String
    let displayName: String
    // The group of the column, or nil when the item is a group.
    private(set) weak var group: ColumnPickerItem?
    var columns: [ColumnPickerItem] = []
    // Whether the column is shown.
    var isChecked = false
    var isExpanded = false

    var isGroup: Bool { group == nil }
    var isColumn: Bool { !isGroup }
    // The column that is always shown can't be changed.
    var isEnabled: Bool { !DetailsLayoutColumnOrder.isRequired(id) }

    init(id: String, displayName: String, group: ColumnPickerItem? = nil) {
        self.id = id
        self.displayName = displayName
        self.group = group
    }
}

// Represents a shown column in ColumnCustomizationPage, in display order.
@MainActor
final class ShownColumnItem {
    let id: String
    let displayName: String
    private unowned let owner: ColumnCustomizationViewModel

    init(id: String, displayName: String, owner: ColumnCustomizationViewModel) {
        self.id = id
        self.displayName = displayName
        self.owner = owner
    }

    // The column that is always shown can't be hidden.
    var isRemovable: Bool { !DetailsLayoutColumnOrder.isRequired(id) }

    // The direction items are sorted by the column, or -1 when they are sorted by another column.
    var sortDirectionIndex: Int {
        get { owner.sortColumnId == id ? owner.sortDirection.rawValue : -1 }
        set {
            if newValue >= 0, newValue != sortDirectionIndex, let direction = SortDirection(rawValue: newValue) {
                owner.setSort(id, direction)
            }
        }
    }
}

// What the user saved: the shown columns in display order, and the sort column, or nil to keep the current sort.
struct ColumnCustomizationResult {
    let columns: [String]
    let sortColumnId: String?
    let sortDirection: SortDirection
}

// Edits which columns of DetailsLayoutPage are shown, their order and the column the items are sorted by.
@MainActor
final class ColumnCustomizationViewModel {
    let propertyChanged = PassthroughSubject<String, Never>()
    private let defaultColumns: [String]
    private let groups: [ColumnPickerItem]
    private let getDisplayName: (String) -> String

    // The groups and the columns of the expanded groups, in display order.
    private(set) var items: [ColumnPickerItem] = []
    // The shown columns in display order.
    private(set) var shownColumns: [ShownColumnItem] = []
    // The column the items are sorted by, or nil when the sort column isn't shown.
    private(set) var sortColumnId: String?
    private(set) var sortDirection: SortDirection

    var searchQuery = "" { didSet { if searchQuery != oldValue { updateItems() } } }

    var saved: ((ColumnCustomizationResult) -> Void)?
    // Runs when the window should close, after saving or canceling.
    var closeRequested: (() -> Void)?

    let title: String
    let description: String?
    var hasDescription: Bool { !(description ?? "").isEmpty }

    init(shownColumns: [String], availableColumns: [String], defaultColumns: [String], getDisplayName: @escaping (String) -> String,
         sortColumnId: String?, sortDirection: SortDirection, title: String, description: String? = nil) {
        self.defaultColumns = defaultColumns
        self.getDisplayName = getDisplayName
        self.sortColumnId = sortColumnId
        self.sortDirection = sortDirection
        self.title = title
        self.description = description

        var seen = Set<String>()
        let columnIds = ([DetailsLayoutColumnIds.name] + availableColumns + shownColumns)
            .filter { !DetailsLayoutColumnOrder.isPinned($0) && seen.insert($0).inserted }
        groups = Dictionary(grouping: columnIds, by: DetailsLayoutColumnGroups.getGroup)
            .sorted { DetailsLayoutColumnGroups.getOrder($0.key) < DetailsLayoutColumnGroups.getOrder($1.key) }
            .map { key, ids in
                let group = ColumnPickerItem(id: key, displayName: DetailsLayoutColumnGroups.getDisplayName(key))
                // Columns the user can't change first, then by name.
                group.columns = ids.map { ColumnPickerItem(id: $0, displayName: getDisplayName($0), group: group) }.sorted {
                    $0.isEnabled != $1.isEnabled ? !$0.isEnabled : $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
                }
                return group
            }
        setShownColumns(shownColumns)
        updateItems()
    }

    // The column that the sort option sorts by, or nil when it doesn't sort by a column.
    static func getSortColumnId(_ sortOption: SortOption) -> String? {
        DetailsLayoutColumnDefinitions.builtIn.first { $0.sortOption == sortOption }?.id
    }

    // Shows or hides the column.
    func toggle(_ item: ColumnPickerItem) {
        guard item.isColumn, item.isEnabled else { return }
        if item.isChecked {
            shownColumns.removeAll { $0.id == item.id }
        } else if !shownColumns.contains(where: { $0.id == item.id }) {
            shownColumns.append(.init(id: item.id, displayName: getDisplayName(item.id), owner: self))
        }
        updateCheckStates()
    }

    // Hides the column.
    func remove(_ item: ShownColumnItem) {
        guard item.isRemovable, let index = shownColumns.firstIndex(where: { $0 === item }) else { return }
        shownColumns.remove(at: index)
        updateCheckStates()
    }

    // Sorts the items by the column.
    func setSort(_ columnId: String, _ direction: SortDirection) {
        sortColumnId = columnId
        sortDirection = direction
        propertyChanged.send("SortColumnId")
    }

    // Moves the column by the number of positions.
    func move(_ item: ShownColumnItem, _ offset: Int) {
        guard let index = shownColumns.firstIndex(where: { $0 === item }) else { return }
        let newIndex = min(max(index + offset, 0), shownColumns.count - 1)
        guard newIndex != index else { return }
        shownColumns.insert(shownColumns.remove(at: index), at: newIndex)
        propertyChanged.send("ShownColumns")
    }

    func restoreDefaults() { setShownColumns(defaultColumns) }

    func save() {
        saved?(.init(columns: shownColumns.map(\.id), sortColumnId: sortColumnId, sortDirection: sortDirection))
        closeRequested?()
    }

    func cancel() { closeRequested?() }

    // Expands or collapses the group, or shows or hides the column.
    func activate(_ item: ColumnPickerItem) {
        if item.isGroup { toggleExpanded(item) } else { toggle(item) }
    }

    func toggleExpanded(_ group: ColumnPickerItem) {
        group.isExpanded.toggle()
        updateItems()
    }

    private func setShownColumns(_ columns: [String]) {
        var seen = Set<String>()
        shownColumns = columns.filter { !DetailsLayoutColumnOrder.isPinned($0) && seen.insert($0).inserted }
            .map { .init(id: $0, displayName: getDisplayName($0), owner: self) }
        updateCheckStates()
    }

    private func updateCheckStates() {
        let shown = Set(shownColumns.map(\.id))
        for column in groups.flatMap(\.columns) { column.isChecked = !column.isEnabled || shown.contains(column.id) }
        propertyChanged.send("ShownColumns")
    }

    private func updateItems() {
        let query = searchQuery.trimmingCharacters(in: .whitespaces)
        items = groups.flatMap { group -> [ColumnPickerItem] in
            let columns = group.columns.filter { query.isEmpty || $0.displayName.localizedCaseInsensitiveContains(query) }
            guard !columns.isEmpty else { return [] }
            if !query.isEmpty { group.isExpanded = true }
            return [group] + (group.isExpanded ? columns : [])
        }
        propertyChanged.send("Items")
    }
}
