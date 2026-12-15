// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesAppControls

@MainActor
final class ToolbarViewModel {
    private let commands = Ioc.default.getRequiredService(ICommandManager.self)
    private let modifiedCommands = Ioc.default.getRequiredService(IModifiableCommandManager.self)
    private let appearance = Ioc.default.getRequiredService(IAppearanceSettingsService.self)

    static let selections: [CommandCodes] = [.selectAll, .invertSelection, .clearSelection]
    static let layouts: [CommandCodes] = [.layoutDetails, .layoutList, .layoutCards, .layoutGrid, .layoutColumns]
    static let sorts: [CommandCodes] = [.sortByName, .sortByDateModified, .sortByDateCreated, .sortByType, .sortBySize, .sortByTag, .sortByPath, .sortAscending, .sortDescending, .sortFoldersFirst, .sortFilesFirst, .sortFilesAndFoldersTogether]
    static let groups: [CommandCodes] = [.groupByNone, .groupByName, .groupByDateModified, .groupByType, .groupBySize, .groupByTag, .groupByFolderPath, .groupAscending, .groupDescending]

    private func make(_ code: CommandCodes, _ execute: @escaping (any IRichCommand, Any?) -> Void) -> ToolbarItem {
        let command = modifiedCommands[code]
        let icon = command.glyph.themedIconStyle
        let item = ToolbarItem(
            itemType: command.isToggle ? .toggleButton : .button, label: command.label,
            themedIcon: icon.isEmpty ? nil : icon, command: { execute(command, $0) }
        )
        item.isEnabled = command.isExecutable
        item.isChecked = command.isOn
        item.keyboardAcceleratorTextOverride = command.hotKeyText
        return item
    }

    // Shared with ToolbarCustomizationPage, whose preview shows the same buttons.
    func item(for entry: ToolbarItemSettingsEntry, execute: @escaping (any IRichCommand, Any?) -> Void) -> ToolbarItem? {
        let item: ToolbarItem
        if let code = entry.commandCode {
            if code == "Separator" || code == "__separator__" { return ToolbarItem(itemType: .separator) }
            guard commands[code].code != .none else { return nil }
            item = make(commands[code].code, execute)
        } else if let group = commands.groups.all.first(where: { $0.name == entry.commandGroup }), !group.commands.isEmpty {
            item = ToolbarItem(itemType: .flyoutButton, label: group.displayName, themedIcon: group.glyph.themedIconStyle)
            item.subItems = group.commands.map { make($0, execute) }
        } else {
            return nil
        }
        if !entry.showIcon { item.themedIcon = nil }
        guard entry.showLabel || item.themedIcon != nil else { return nil }
        item.showsLabel = entry.showLabel
        return item
    }

    func items(for page: BaseShellPage?, in window: NSWindow?) -> [ToolbarItem] {
        let execute: (any IRichCommand, Any?) -> Void = { [weak window] in App.execute($0, in: window, parameter: $1) }
        let make = { self.make($0, execute) }
        func flyout(_ title: String, icon: String, codes: [CommandCodes]) -> ToolbarItem {
            let item = ToolbarItem(itemType: .flyoutButton, label: title.getLocalizedResource(), themedIcon: icon)
            item.subItems = codes.map(make)
            return item
        }

        var items: [ToolbarItem] = []
        if let page, ![.home, .settings, .releaseNotes].contains(page.pageType) {
            let settings = appearance.customToolbarItems
            let defaults: [ToolbarItemSettingsEntry] = [
                .init(commandGroup: "NewItem", showLabel: true), .init(commandCode: "Separator"),
                .init(commandCode: "CutItem"), .init(commandCode: "CopyItem"), .init(commandCode: "PasteItem"),
                .init(commandCode: "Rename"), .init(commandCode: "ShareItem"), .init(commandCode: "DeleteItem"),
                .init(commandCode: "OpenProperties")
            ]
            var entries = settings?["AlwaysVisible"] ?? defaults
            if page.pageType == .recycleBin {
                let trashEntries = settings?["RecycleBin"] ?? ["EmptyRecycleBin", "RestoreAllRecycleBin", "RestoreRecycleBin"].map {
                    ToolbarItemSettingsEntry(commandCode: $0, showLabel: true)
                }
                if !trashEntries.isEmpty { entries += [.init(commandCode: "Separator")] + trashEntries }
            } else {
                entries += settings?["OtherContexts"] ?? []
            }
            items += entries.compactMap { item(for: $0, execute: execute) }
        }

        let layoutIcon = switch page?.displayedLayoutType {
        case .list: "IconLayout.List"
        case .cards: "IconLayout.Cards"
        case .grid: "IconLayout.Grid"
        case .columns: "IconLayout.Columns"
        default: "IconLayout.Details"
        }
        let sort = flyout("Sorting", icon: "Sorting", codes: [])
        sort.subItems = [flyout("SortBy", icon: "Sorting", codes: Self.sorts), flyout("GroupBy", icon: "Grouping", codes: Self.groups)]
        var trailing = [make(.toggleFilterHeader)]
        // Upstream x:Loads Selection, Sort and Layout only while IsPageTypeNotHome.
        if page?.pageType != .home {
            trailing += [flyout("Selection", icon: "SelectMode", codes: Self.selections), sort, flyout("Layout", icon: layoutIcon, codes: Self.layouts)]
        }
        // Upstream shows this button while ShouldPreviewPaneBeDisplayed, which rules out Home, Settings and Release Notes.
        if let page, ![.home, .settings, .releaseNotes].contains(page.pageType) { trailing.append(make(.toggleInfoPane)) }
        for item in trailing {
            item.isTrailingAligned = true
            item.overflowBehavior = .never
        }
        return items + trailing
    }
}
