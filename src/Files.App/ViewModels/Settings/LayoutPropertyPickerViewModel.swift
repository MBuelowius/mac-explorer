// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine

// Represents a group or a choice in LayoutPropertyPickerPage.
@MainActor
final class LayoutPropertyPickerItem {
    let displayName: String
    // The group of the choice, or nil when the item is a group.
    private(set) weak var group: LayoutPropertyPickerItem?
    let choice: LayoutPropertyChoice?
    var choices: [LayoutPropertyPickerItem] = []
    var isSelected = false
    var isExpanded = false

    var isGroup: Bool { choice == nil }
    var isChoice: Bool { !isGroup }

    init(_ displayName: String, group: LayoutPropertyPickerItem? = nil, choice: LayoutPropertyChoice? = nil) {
        self.displayName = displayName
        self.group = group
        self.choice = choice
    }
}

// Chooses the property that items are sorted or grouped by from a grouped list.
@MainActor
final class LayoutPropertyPickerViewModel {
    let propertyChanged = PassthroughSubject<String, Never>()
    private let groups: [LayoutPropertyPickerItem]
    private let firstItem: LayoutPropertyPickerItem?
    private(set) var selectedItem: LayoutPropertyPickerItem?

    // The groups and the choices of the expanded groups, in display order.
    private(set) var items: [LayoutPropertyPickerItem] = []

    var searchQuery = "" { didSet { if searchQuery != oldValue { updateItems() } } }

    // Runs when the user confirms the choice.
    var selected: ((LayoutPropertyChoice) -> Void)?
    // Runs when the window should close, after selecting or canceling.
    var closeRequested: (() -> Void)?

    let title: String
    let description: String
    let searchPlaceholder: String

    // firstChoice is listed before the groups, such as not grouping at all, and choices doesn't include it.
    init(title: String, description: String, searchPlaceholder: String, choices: [LayoutPropertyChoice],
         selectedChoice: LayoutPropertyChoice?, firstChoice: LayoutPropertyChoice? = nil) {
        self.title = title
        self.description = description
        self.searchPlaceholder = searchPlaceholder

        groups = Dictionary(grouping: choices) { DetailsLayoutColumnGroups.getGroup($0.columnId ?? $0.propertyId) }
            .sorted { DetailsLayoutColumnGroups.getOrder($0.key) < DetailsLayoutColumnGroups.getOrder($1.key) }
            .map { key, groupChoices in
                let group = LayoutPropertyPickerItem(DetailsLayoutColumnGroups.getDisplayName(key))
                // Dictionary(grouping:) keeps each group's choices in their original order.
                group.choices = groupChoices.map { LayoutPropertyPickerItem($0.displayName, group: group, choice: $0) }
                return group
            }
        firstItem = firstChoice.map { LayoutPropertyPickerItem($0.displayName, choice: $0) }

        selectedItem = firstChoice != nil && firstChoice === selectedChoice
            ? firstItem
            : groups.flatMap(\.choices).first { $0.choice === selectedChoice }
        selectedItem?.isSelected = true
        selectedItem?.group?.isExpanded = true
        updateItems()
    }

    // Expands or collapses the group, or selects the choice.
    func activate(_ item: LayoutPropertyPickerItem) {
        if item.isGroup { return toggleExpanded(item) }
        guard item !== selectedItem else { return }
        selectedItem?.isSelected = false
        selectedItem = item
        item.isSelected = true
        propertyChanged.send("SelectedItem")
    }

    func toggleExpanded(_ group: LayoutPropertyPickerItem) {
        group.isExpanded.toggle()
        updateItems()
    }

    func select() {
        if let choice = selectedItem?.choice { selected?(choice) }
        closeRequested?()
    }

    func cancel() { closeRequested?() }

    private func updateItems() {
        let query = searchQuery.trimmingCharacters(in: .whitespaces)
        items = (firstItem.map { [$0] } ?? []) + groups.flatMap { group -> [LayoutPropertyPickerItem] in
            let choices = group.choices.filter { query.isEmpty || $0.displayName.localizedCaseInsensitiveContains(query) }
            guard !choices.isEmpty else { return [] }
            if !query.isEmpty { group.isExpanded = true }
            return [group] + (group.isExpanded ? choices : [])
        }
        propertyChanged.send("Items")
    }
}
