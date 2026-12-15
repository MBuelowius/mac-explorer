// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
enum ContentPageContextFlyoutFactory {
    static func items(for page: BaseShellPage, hasSelection: Bool, extended: Bool) -> [ContextMenuFlyoutItemViewModel] {
        let commands = Ioc.default.getRequiredService(IModifiableCommandManager.self)
        let settings = Ioc.default.getRequiredService(IGeneralSettingsService.self)
        func entries(_ codes: [CommandCodes]) -> [ContextMenuFlyoutItemViewModel] {
            codes.map { .command(commands[$0]) }
        }

        if hasSelection, page.pageType == .ftp {
            var codes: [CommandCodes] = [.openItem]
            if settings.showOpenInNewTab { codes.append(.openInNewTab) }
            if settings.showOpenInNewWindow { codes.append(.openInNewWindow) }
            if settings.showOpenInNewPane { codes += [.openInNewPane, .openInOtherPane] }
            codes.append(.copyItemPath)
            if extended { codes.append(.copyItemPathWithQuotes) }
            return entries(codes)
        }

        if hasSelection {
            var open: [CommandCodes] = [.openItem, .openItemWithApplicationPicker, .openParentFolder]
            if settings.showOpenInNewTab { open.append(.openInNewTab) }
            if settings.showOpenInNewWindow { open.append(.openInNewWindow) }
            if settings.showOpenInNewPane { open += [.openInNewPane, .openInOtherPane] }
            if page.pageType == .zipFolder { return entries(open) }
            var other: [CommandCodes] = [.downloadNow, .removeDownload, .pinFolderToSidebar, .unpinFolderFromSidebar, .launchPreviewPopup, .openProperties]
            if settings.showOpenTerminal { other.insert(.openTerminal, at: 0) }
            var edit: [CommandCodes] = [.cutItem, .copyItem, .pasteItemToSelection]
            if settings.showCopyPath { edit.append(.copyItemPath) }
            if settings.showCreateFolderWithSelection { edit.append(.createFolderWithSelection) }
            if settings.showCreateShortcut { edit.append(.createShortcut) }
            edit += [.rename, .shareItem, .deleteItem]
            if extended { edit += (settings.showCopyPath ? [.copyItemPathWithQuotes] : []) + [.deleteItemPermanently] }
            // The helper drops commands that cannot run and then empty submenus, which matches upstream's CanCompress/CanDecompress.
            let zip = RichGlyph(themedIconStyle: "App.ThemedIcons.Zip")
            let archives: [ContextMenuFlyoutItemViewModel] = settings.showCompressionOptions ? [
                .submenu("Compress".getLocalizedResource(), entries([.compressIntoArchive, .compressIntoZip, .compressIntoSevenZip]), glyph: zip),
                .submenu("Extract".getLocalizedResource(), entries([.decompressArchive, .decompressArchiveHereSmart, .decompressArchiveHere,
                                                                    .decompressArchiveToChildFolder]), glyph: zip)
            ] : []
            let tags: [ContextMenuFlyoutItemViewModel] = settings.showEditTagsMenu ? [.separator, .submenu("EditTags".getLocalizedResource(),
                [.fileTags, .separator] + entries([.removeTags]), glyph: RichGlyph(themedIconStyle: "App.ThemedIcons.TagEdit"))] : []
            return entries(open) + [.separator] + entries(edit) + [.separator] + archives + entries(other) + tags
        }

        let layouts: [CommandCodes] = [.layoutDetails, .layoutList, .layoutCards, .layoutGrid, .layoutColumns, .layoutAdaptive]
        var sort: [CommandCodes] = [.sortByName, .sortByDateModified, .sortByDateCreated, .sortByType, .sortBySize, .sortByTag]
        var group = entries([.groupByNone, .groupByName])
        group += [
            .submenu("DateModifiedLowerCase".getLocalizedResource(), entries([.groupByDateModifiedDay, .groupByDateModifiedMonth, .groupByDateModifiedYear]))
        ]
        group += entries([.groupByType, .groupBySize, .groupByTag])
        if page.pageType == .searchResults {
            sort.append(.sortByPath)
            group += entries([.groupByFolderPath])
        }
        if page.pageType == .recycleBin {
            sort += [.sortByOriginalFolder, .sortByDateDeleted]
            group += entries([.groupByOriginalFolder])
            group += [.submenu("DateDeleted".getLocalizedResource(), entries([.groupByDateDeletedDay, .groupByDateDeletedMonth, .groupByDateDeletedYear]))]
        }
        var result: [ContextMenuFlyoutItemViewModel] = [
            .submenu("Layout".getLocalizedResource(), entries(layouts), glyph: RichGlyph(themedIconStyle: "App.ThemedIcons.IconLayout.Grid")),
            .submenu("SortBy".getLocalizedResource(), entries(sort) + [.separator, .action("MoreSortOptionsEllipsis".getLocalizedResource()) {
                showOptionPicker(sortChoices, isGroup: false, in: page.window)
            }, .separator] + entries([.sortAscending, .sortDescending]), glyph: RichGlyph(themedIconStyle: "App.ThemedIcons.Sorting")),
            .submenu("GroupBy".getLocalizedResource(), group + [.separator, .action("MoreGroupsEllipsis".getLocalizedResource()) {
                showOptionPicker(groupChoices, isGroup: true, in: page.window)
            }, .separator] + entries([.groupAscending, .groupDescending]),
                     glyph: RichGlyph(themedIconStyle: "App.ThemedIcons.Grouping")),
            .command(commands[.refreshItems]),
            .separator,
            .submenu("BaseLayoutContextFlyoutNew/Label".getLocalizedResource(), entries([.createFolder, .createFile, .createShortcutFromDialog]),
                     glyph: RichGlyph(themedIconStyle: "App.ThemedIcons.New.Item"))
        ]
        result += entries([.pasteItem, .pasteItemAsShortcut, .selectAll, .autoFitColumns, .customizeColumns])
        if settings.showOpenTerminal { result += entries([.openTerminal]) }
        if extended { result += entries([.copyPath, .copyPathWithQuotes]) }
        return result
    }

    // Every built-in option with the column that decides its group in the picker, as upstream's PropertyId does.
    private static let sortChoices: [(CommandCodes, column: String, label: String?)] = [
        (.sortByName, DetailsLayoutColumnIds.name, nil), (.sortByDateModified, DetailsLayoutColumnIds.dateModified, nil),
        (.sortByDateCreated, DetailsLayoutColumnIds.dateCreated, nil), (.sortByType, DetailsLayoutColumnIds.itemType, nil),
        (.sortBySize, DetailsLayoutColumnIds.size, nil), (.sortBySyncStatus, DetailsLayoutColumnIds.status, nil),
        (.sortByTag, DetailsLayoutColumnIds.tag, nil), (.sortByPath, DetailsLayoutColumnIds.path, nil),
        (.sortByOriginalFolder, DetailsLayoutColumnIds.originalPath, nil), (.sortByDateDeleted, DetailsLayoutColumnIds.dateDeleted, nil)
    ]
    private static let groupChoices: [(CommandCodes, column: String, label: String?)] = [
        (.groupByNone, "", "None"), (.groupByName, DetailsLayoutColumnIds.name, nil),
        (.groupByDateModifiedDay, DetailsLayoutColumnIds.dateModified, "DayUpdated"),
        (.groupByDateModifiedMonth, DetailsLayoutColumnIds.dateModified, "MonthUpdated"),
        (.groupByDateModifiedYear, DetailsLayoutColumnIds.dateModified, "YearUpdated"),
        (.groupByType, DetailsLayoutColumnIds.itemType, nil), (.groupBySize, DetailsLayoutColumnIds.size, nil),
        (.groupBySyncStatus, DetailsLayoutColumnIds.status, nil), (.groupByTag, DetailsLayoutColumnIds.tag, nil),
        (.groupByFolderPath, DetailsLayoutColumnIds.path, nil), (.groupByOriginalFolder, DetailsLayoutColumnIds.originalPath, nil),
        (.groupByDateDeletedDay, DetailsLayoutColumnIds.dateDeleted, "DayDeleted"),
        (.groupByDateDeletedMonth, DetailsLayoutColumnIds.dateDeleted, "MonthDeleted"),
        (.groupByDateDeletedYear, DetailsLayoutColumnIds.dateDeleted, "YearDeleted")
    ]

    // macOS: upstream adds "More sort options…" only when Windows property columns or built-ins outside the folder's list
    // are left out of the menu. The port lists every built-in and has no property columns, so that condition would hide
    // the searchable picker everywhere; the entry is always shown and the picker lists every option, as upstream's does.
    private static func showOptionPicker(_ options: [(CommandCodes, column: String, label: String?)], isGroup: Bool, in window: NSWindow?) {
        let commands = Ioc.default.getRequiredService(IModifiableCommandManager.self)
        let choices = options.compactMap { code, column, label -> (LayoutPropertyChoice, any IRichCommand)? in
            let command = commands[code]
            guard command.isExecutable else { return nil }
            return (LayoutPropertyChoice(displayName: label?.getLocalizedResource() ?? command.label, builtInOption: nil,
                                         propertyId: column, columnId: column), command)
        }
        let none = choices.first { $0.1.code == .groupByNone }?.0
        let picker = LayoutPropertyPickerViewModel(
            title: (isGroup ? "ChooseGrouping" : "ChooseSorting").getLocalizedResource(),
            description: (isGroup ? "ChooseGroupingDescription" : "ChooseSortingDescription").getLocalizedResource(),
            searchPlaceholder: (isGroup ? "SearchGroupingCategories" : "SearchSortingCategories").getLocalizedResource(),
            choices: choices.map(\.0).filter { $0 !== none }, selectedChoice: choices.first { $0.1.isOn }?.0, firstChoice: none)
        picker.selected = { choice in
            guard let command = choices.first(where: { $0.0 === choice })?.1 else { return }
            App.execute(command, in: window)
        }
        ColumnCustomizationWindow.show(picker)
    }
}
