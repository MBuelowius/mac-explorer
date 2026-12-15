// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
enum ContentPageContextFlyoutFactory {
    static func items(for page: BaseShellPage, hasSelection: Bool, extended: Bool) -> [ContextMenuFlyoutItemViewModel] {
        let commands = Ioc.default.getRequiredService(IModifiableCommandManager.self)
        let settings = Ioc.default.getRequiredService(IGeneralSettingsService.self)
        func entries(_ codes: [CommandCodes]) -> [ContextMenuFlyoutItemViewModel] {
            codes.map { .command(commands[$0]) }
        }

        if hasSelection {
            var open: [CommandCodes] = [.openItem, .openItemWithApplicationPicker, .openParentFolder]
            if settings.showOpenInNewTab { open.append(.openInNewTab) }
            if settings.showOpenInNewWindow { open.append(.openInNewWindow) }
            if settings.showOpenInNewPane { open += [.openInNewPane, .openInOtherPane] }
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
            .submenu("SortBy".getLocalizedResource(), entries(sort) + [.separator] + entries([.sortAscending, .sortDescending]),
                     glyph: RichGlyph(themedIconStyle: "App.ThemedIcons.Sorting")),
            .submenu("GroupBy".getLocalizedResource(), group + [.separator] + entries([.groupAscending, .groupDescending]),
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
}
