// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Foundation

@MainActor
final class CommandManager: ICommandManager {
    let none: any IRichCommand = NoneCommand()
    let groups = CommandGroups()
    let propertyChanged = PassthroughSubject<Void, Never>()

    private let settings: any IActionsSettingsService
    private let actions: [ActionCommand]
    private let commands: [CommandCodes: ActionCommand]
    private var subscriptions: Set<AnyCancellable> = []

    init(ioc: Ioc = .default) {
        settings = ioc.getRequiredService(IActionsSettingsService.self)
        actions = Self.createCommands(ioc)
        commands = Dictionary(uniqueKeysWithValues: actions.map { ($0.code, $0) })
        let content = ioc.getRequiredService(IContentPageContext.self)
        for action in actions { action.contentPageContext = content }

        settings.propertyChanged.sink { [weak self] key in
            if key == "ActionsV2" {
                self?.overwriteKeyBindings()
                self?.propertyChanged.send()
            }
        }.store(in: &subscriptions)

        let changes: [PassthroughSubject<String, Never>] = [
            content.propertyChanged,
            ioc.getRequiredService(IDisplayPageContext.self).propertyChanged,
            ioc.getRequiredService(IHomePageContext.self).propertyChanged,
            ioc.getRequiredService(IMultitaskingContext.self).propertyChanged,
            ioc.getRequiredService(IShelfContext.self).propertyChanged,
            ioc.getRequiredService(ISidebarContext.self).propertyChanged,
            ioc.getRequiredService(ITagsContext.self).propertyChanged,
            ioc.getRequiredService(IWindowContext.self).propertyChanged,
            ioc.getRequiredService(IFoldersSettingsService.self).propertyChanged,
            ioc.getRequiredService(ILayoutSettingsService.self).propertyChanged,
            ioc.getRequiredService(IAppearanceSettingsService.self).propertyChanged,
            ioc.getRequiredService(IGeneralSettingsService.self).propertyChanged,
            ioc.getRequiredService(IInfoPaneSettingsService.self).propertyChanged,
            ioc.getRequiredService(IDevToolsSettingsService.self).propertyChanged,
        ]
        for change in changes {
            change.sink { [weak self] _ in self?.propertyChanged.send() }.store(in: &subscriptions)
        }
        let stateChanges = [
            ioc.getRequiredService(IMultiPanesContext.self).shellPaneArrangementChanged,
            ioc.getRequiredService(IStorageTrashBinService.self).stateChanged,
            ioc.getRequiredService(IAppThemeModeService.self).appThemeModeChanged,
        ]
        for change in stateChanges {
            change.sink { [weak self] in self?.propertyChanged.send() }.store(in: &subscriptions)
        }

        overwriteKeyBindings()
    }

    var all: [any IRichCommand] { [none] + actions }

    subscript(code: CommandCodes) -> any IRichCommand { commands[code] ?? none }

    subscript(code: String) -> any IRichCommand {
        guard let value = CommandCodes.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(code) == .orderedSame }) else {
            return none
        }
        return self[value]
    }

    subscript(hotKey: HotKey) -> any IRichCommand {
        guard !hotKey.isNone, !hotKey.modifier.contains(.win) else { return none }
        var defaultCommand: ActionCommand?
        for command in actions where command.hotKeys.contains(where: {
            $0.key == hotKey.key && $0.modifier == hotKey.modifier
        }) {
            // macOS: shortcuts can collide after modifier translation. Prefer an explicit user binding.
            if command.isCustomHotKeys { return command }
            if defaultCommand == nil { defaultCommand = command }
        }
        return defaultCommand ?? none
    }

    private func overwriteKeyBindings() {
        let overrides = Dictionary(grouping: settings.actionsV2 ?? [], by: { $0.commandCode.lowercased() })
        var claimed: Set<HotKey> = []
        var defaultCommands: [ActionCommand] = []

        // macOS: translated or edited shortcuts can collide. Assign a chord to one command
        // so keyboard routing and AppKit menu equivalents agree.
        for command in actions {
            if let bindings = overrides[command.code.rawValue.lowercased()] {
                let custom = bindings.flatMap { HotKeyCollection.parse($0.keyBinding, localized: false) }
                let available = HotKeyCollection(custom).filter { claimed.insert(HotKey($0.key, $0.modifier)).inserted }
                command.applyKeyBindings(HotKeyCollection(available), isCustom: true)
            } else {
                defaultCommands.append(command)
            }
        }

        for command in defaultCommands {
            let available = command.defaultHotKeys.filter { claimed.insert(HotKey($0.key, $0.modifier)).inserted }
            command.applyKeyBindings(HotKeyCollection(available), isCustom: false)
        }
    }

    private static func createCommands(_ ioc: Ioc) -> [ActionCommand] {
        [
            ActionCommand(.addItem, AddItemAction(ioc: ioc)),
            ActionCommand(.arrangePanesHorizontally, ArrangePanesHorizontallyAction(ioc: ioc)),
            ActionCommand(.arrangePanesVertically, ArrangePanesVerticallyAction(ioc: ioc)),
            ActionCommand(.autoFitColumns, AutoFitColumnsAction(ioc: ioc)),
            ActionCommand(.calculateFolderSize, CalculateFolderSizeAction(ioc: ioc)),
            ActionCommand(.clearSelection, ClearSelectionAction(ioc: ioc)),
            ActionCommand(.closeActivePane, CloseActivePaneAction(ioc: ioc)),
            ActionCommand(.closeAllTabs, CloseAllTabsAction(ioc: ioc)),
            ActionCommand(.closeOtherTabsSelected, CloseOtherTabsSelectedAction(ioc: ioc)),
            ActionCommand(.closeSelectedTab, CloseSelectedTabAction(ioc: ioc)),
            ActionCommand(.closeTabsToTheLeftSelected, CloseTabsToTheLeftSelectedAction(ioc: ioc)),
            ActionCommand(.closeTabsToTheRightSelected, CloseTabsToTheRightSelectedAction(ioc: ioc)),
            ActionCommand(.compressIntoArchive, CompressIntoArchiveAction(ioc: ioc)),
            ActionCommand(.compressIntoSevenZip, CompressIntoSevenZipAction(ioc: ioc)),
            ActionCommand(.compressIntoZip, CompressIntoZipAction(ioc: ioc)),
            ActionCommand(.copyItem, CopyItemAction(ioc: ioc)),
            ActionCommand(.copyItemFromHome, CopyItemFromHomeAction(ioc: ioc)),
            ActionCommand(.copyItemFromShelf, CopyItemFromShelfAction(ioc: ioc)),
            ActionCommand(.copyItemFromSidebar, CopyItemFromSidebarAction(ioc: ioc)),
            ActionCommand(.copyItemPath, CopyItemPathAction(ioc: ioc)),
            ActionCommand(.copyItemPathWithQuotes, CopyItemPathWithQuotesAction(ioc: ioc)),
            ActionCommand(.copyPath, CopyPathAction(ioc: ioc)),
            ActionCommand(.copyPathWithQuotes, CopyPathWithQuotesAction(ioc: ioc)),
            ActionCommand(.createFile, CreateFileAction(ioc: ioc)),
            ActionCommand(.createFolder, CreateFolderAction(ioc: ioc)),
            ActionCommand(.createFolderWithSelection, CreateFolderWithSelectionAction(ioc: ioc)),
            ActionCommand(.createShortcut, CreateShortcutAction(ioc: ioc)),
            ActionCommand(.createShortcutFromDialog, CreateShortcutFromDialogAction(ioc: ioc)),
            ActionCommand(.customizeColumns, CustomizeColumnsAction(ioc: ioc)),
            ActionCommand(.customizeToolbar, CustomizeToolbarAction(ioc: ioc)),
            ActionCommand(.cutItem, CutItemAction(ioc: ioc)),
            ActionCommand(.cutItemFromShelf, CutItemFromShelfAction(ioc: ioc)),
            ActionCommand(.decompressArchive, DecompressArchiveAction(ioc: ioc)),
            ActionCommand(.decompressArchiveHere, DecompressArchiveHereAction(ioc: ioc)),
            ActionCommand(.decompressArchiveHereSmart, DecompressArchiveHereSmartAction(ioc: ioc)),
            ActionCommand(.decompressArchiveToChildFolder, DecompressArchiveToChildFolderAction(ioc: ioc)),
            ActionCommand(.deleteItem, DeleteItemAction(ioc: ioc)),
            ActionCommand(.deleteItemFromShelf, DeleteItemFromShelfAction(ioc: ioc)),
            ActionCommand(.deleteItemPermanently, DeleteItemPermanentlyAction(ioc: ioc)),
            ActionCommand(.downloadNow, DownloadNowAction(ioc: ioc)),
            ActionCommand(.duplicateSelectedTab, DuplicateSelectedTabAction(ioc: ioc)),
            ActionCommand(.editInNotepad, EditInNotepadAction(ioc: ioc)),
            ActionCommand(.editPath, EditPathAction(ioc: ioc)),
            ActionCommand(.emptyRecycleBin, EmptyRecycleBinAction(ioc: ioc)),
            ActionCommand(.enterCompactOverlay, EnterCompactOverlayAction(ioc: ioc)),
            ActionCommand(.exitCompactOverlay, ExitCompactOverlayAction(ioc: ioc)),
            ActionCommand(.flattenFolder, FlattenFolderAction(ioc: ioc)),
            ActionCommand(.focusOtherPane, FocusOtherPaneAction(ioc: ioc)),
            ActionCommand(.gitClone, GitCloneAction(ioc: ioc)),
            ActionCommand(.gitFetch, GitFetchAction(ioc: ioc)),
            ActionCommand(.gitInit, GitInitAction(ioc: ioc)),
            ActionCommand(.gitPull, GitPullAction(ioc: ioc)),
            ActionCommand(.gitPush, GitPushAction(ioc: ioc)),
            ActionCommand(.gitSync, GitSyncAction(ioc: ioc)),
            ActionCommand(.goToFolderAlias, GoToFolderAliasAction(ioc: ioc)),
            ActionCommand(.groupAscending, GroupAscendingAction(ioc: ioc)),
            ActionCommand(.groupByDateDeleted, GroupByDateDeletedAction(ioc: ioc)),
            ActionCommand(.groupByDateDeletedDay, GroupByDateDeletedDayAction(ioc: ioc)),
            ActionCommand(.groupByDateDeletedMonth, GroupByDateDeletedMonthAction(ioc: ioc)),
            ActionCommand(.groupByDateDeletedYear, GroupByDateDeletedYearAction(ioc: ioc)),
            ActionCommand(.groupByDateModified, GroupByDateModifiedAction(ioc: ioc)),
            ActionCommand(.groupByDateModifiedDay, GroupByDateModifiedDayAction(ioc: ioc)),
            ActionCommand(.groupByDateModifiedMonth, GroupByDateModifiedMonthAction(ioc: ioc)),
            ActionCommand(.groupByDateModifiedYear, GroupByDateModifiedYearAction(ioc: ioc)),
            ActionCommand(.groupByFolderPath, GroupByFolderPathAction(ioc: ioc)),
            ActionCommand(.groupByMonth, GroupByMonthAction(ioc: ioc)),
            ActionCommand(.groupByName, GroupByNameAction(ioc: ioc)),
            ActionCommand(.groupByNone, GroupByNoneAction(ioc: ioc)),
            ActionCommand(.groupByOriginalFolder, GroupByOriginalFolderAction(ioc: ioc)),
            ActionCommand(.groupBySize, GroupBySizeAction(ioc: ioc)),
            ActionCommand(.groupBySyncStatus, GroupBySyncStatusAction(ioc: ioc)),
            ActionCommand(.groupByTag, GroupByTagAction(ioc: ioc)),
            ActionCommand(.groupByType, GroupByTypeAction(ioc: ioc)),
            ActionCommand(.groupByYear, GroupByYearAction(ioc: ioc)),
            ActionCommand(.groupDescending, GroupDescendingAction(ioc: ioc)),
            ActionCommand(.installCertificate, InstallCertificateAction(ioc: ioc)),
            ActionCommand(.installFont, InstallFontAction(ioc: ioc)),
            ActionCommand(.invertSelection, InvertSelectionAction(ioc: ioc)),
            ActionCommand(.launchPreviewPopup, LaunchPreviewPopupAction(ioc: ioc)),
            ActionCommand(.layoutAdaptive, LayoutAdaptiveAction(ioc: ioc)),
            ActionCommand(.layoutCards, LayoutCardsAction(ioc: ioc)),
            ActionCommand(.layoutColumns, LayoutColumnsAction(ioc: ioc)),
            ActionCommand(.layoutDecreaseSize, LayoutDecreaseSizeAction(ioc: ioc)),
            ActionCommand(.layoutDetails, LayoutDetailsAction(ioc: ioc)),
            ActionCommand(.layoutGrid, LayoutGridAction(ioc: ioc)),
            ActionCommand(.layoutIncreaseSize, LayoutIncreaseSizeAction(ioc: ioc)),
            ActionCommand(.layoutList, LayoutListAction(ioc: ioc)),
            ActionCommand(.navigateBack, NavigateBackAction(ioc: ioc)),
            ActionCommand(.navigateForward, NavigateForwardAction(ioc: ioc)),
            ActionCommand(.navigateHome, NavigateHomeAction(ioc: ioc)),
            ActionCommand(.navigateUp, NavigateUpAction(ioc: ioc)),
            ActionCommand(.newTab, NewTabAction(ioc: ioc)),
            ActionCommand(.newWindow, NewWindowAction(ioc: ioc)),
            ActionCommand(.nextTab, NextTabAction(ioc: ioc)),
            ActionCommand(.openAllTagged, OpenAllTaggedAction(ioc: ioc)),
            ActionCommand(.openCommandPalette, OpenCommandPaletteAction(ioc: ioc)),
            ActionCommand(.openCurrentFolderInOtherPane, OpenCurrentFolderInOtherPaneAction(ioc: ioc)),
            ActionCommand(.openFileLocation, OpenFileLocationAction(ioc: ioc)),
            ActionCommand(.openHelp, OpenHelpAction()),
            ActionCommand(.openInIDE, OpenInIDEAction(ioc: ioc)),
            ActionCommand(.openInNewPane, OpenInNewPaneAction(ioc: ioc)),
            ActionCommand(.openInNewPaneFromHome, OpenInNewPaneFromHomeAction(ioc: ioc)),
            ActionCommand(.openInNewPaneFromSidebar, OpenInNewPaneFromSidebarAction(ioc: ioc)),
            ActionCommand(.openInNewTab, OpenInNewTabAction(ioc: ioc)),
            ActionCommand(.openInNewTabFromHome, OpenInNewTabFromHomeAction(ioc: ioc)),
            ActionCommand(.openInNewTabFromSidebar, OpenInNewTabFromSidebarAction(ioc: ioc)),
            ActionCommand(.openInNewWindow, OpenInNewWindowAction(ioc: ioc)),
            ActionCommand(.openInNewWindowFromHome, OpenInNewWindowFromHomeAction(ioc: ioc)),
            ActionCommand(.openInNewWindowFromSidebar, OpenInNewWindowFromSidebarAction(ioc: ioc)),
            ActionCommand(.openInOtherPane, OpenInOtherPaneAction(ioc: ioc)),
            ActionCommand(.openInOtherPaneFromHome, OpenInOtherPaneFromHomeAction(ioc: ioc)),
            ActionCommand(.openInOtherPaneFromSidebar, OpenInOtherPaneFromSidebarAction(ioc: ioc)),
            ActionCommand(.openItem, OpenItemAction(ioc: ioc)),
            ActionCommand(.openItemWithApplicationPicker, OpenItemWithApplicationPickerAction(ioc: ioc)),
            ActionCommand(.openLogFile, OpenLogFileAction()),
            ActionCommand(.openParentFolder, OpenParentFolderAction(ioc: ioc)),
            ActionCommand(.openProperties, OpenPropertiesAction(ioc: ioc)),
            ActionCommand(.openClassicProperties, OpenClassicPropertiesAction(ioc: ioc)),
            ActionCommand(.openReleaseNotes, OpenReleaseNotesAction(ioc: ioc)),
            ActionCommand(.openRepoInIDE, OpenRepoInIDEAction(ioc: ioc)),
            ActionCommand(.openSettings, OpenSettingsAction(ioc: ioc)),
            ActionCommand(.openSettingsFile, OpenSettingsFileAction(ioc: ioc)),
            ActionCommand(.openTerminal, OpenTerminalAction(ioc: ioc)),
            ActionCommand(.openTerminalFromHome, OpenTerminalFromHomeAction(ioc: ioc)),
            ActionCommand(.openTerminalFromSidebar, OpenTerminalFromSidebarAction(ioc: ioc)),
            ActionCommand(.pasteItem, PasteItemAction(ioc: ioc)),
            ActionCommand(.pasteItemAsShortcut, PasteItemAsShortcutAction(ioc: ioc)),
            ActionCommand(.pasteItemToSelection, PasteItemToSelectionAction(ioc: ioc)),
            ActionCommand(.pinFolderToSidebar, PinFolderToSidebarAction(ioc: ioc)),
            ActionCommand(.playAll, PlayAllAction(ioc: ioc)),
            ActionCommand(.previousTab, PreviousTabAction(ioc: ioc)),
            ActionCommand(.redo, RedoAction(ioc: ioc)),
            ActionCommand(.refreshItems, RefreshItemsAction(ioc: ioc)),
            ActionCommand(.removeDownload, RemoveDownloadAction(ioc: ioc)),
            ActionCommand(.removeTags, RemoveTagsAction(ioc: ioc)),
            ActionCommand(.rename, RenameAction(ioc: ioc)),
            ActionCommand(.reopenClosedTab, ReopenClosedTabAction(ioc: ioc)),
            ActionCommand(.restoreAllRecycleBin, RestoreAllRecycleBinAction(ioc: ioc)),
            ActionCommand(.restoreRecycleBin, RestoreRecycleBinAction(ioc: ioc)),
            ActionCommand(.rotateLeft, RotateLeftAction(ioc: ioc)),
            ActionCommand(.rotateRight, RotateRightAction(ioc: ioc)),
            ActionCommand(.search, SearchAction(ioc: ioc)),
            ActionCommand(.selectAll, SelectAllAction(ioc: ioc)),
            ActionCommand(.setAsAppBackground, SetAsAppBackgroundAction(ioc: ioc)),
            ActionCommand(.setAsWallpaperBackground, SetAsWallpaperBackgroundAction(ioc: ioc)),
            ActionCommand(.setDarkTheme, SetDarkThemeAction(ioc: ioc)),
            ActionCommand(.setDefaultTheme, SetDefaultThemeAction(ioc: ioc)),
            ActionCommand(.setLightTheme, SetLightThemeAction(ioc: ioc)),
            ActionCommand(.shareItem, ShareItemAction(ioc: ioc)),
            ActionCommand(.sortAscending, SortAscendingAction(ioc: ioc)),
            ActionCommand(.sortByDateCreated, SortByDateCreatedAction(ioc: ioc)),
            ActionCommand(.sortByDateDeleted, SortByDateDeletedAction(ioc: ioc)),
            ActionCommand(.sortByDateModified, SortByDateModifiedAction(ioc: ioc)),
            ActionCommand(.sortByName, SortByNameAction(ioc: ioc)),
            ActionCommand(.sortByOriginalFolder, SortByOriginalFolderAction(ioc: ioc)),
            ActionCommand(.sortByPath, SortByPathAction(ioc: ioc)),
            ActionCommand(.sortBySize, SortBySizeAction(ioc: ioc)),
            ActionCommand(.sortBySyncStatus, SortBySyncStatusAction(ioc: ioc)),
            ActionCommand(.sortByTag, SortByTagAction(ioc: ioc)),
            ActionCommand(.sortByType, SortByTypeAction(ioc: ioc)),
            ActionCommand(.sortDescending, SortDescendingAction(ioc: ioc)),
            ActionCommand(.sortFilesAndFoldersTogether, SortFilesAndFoldersTogetherAction(ioc: ioc)),
            ActionCommand(.sortFilesFirst, SortFilesFirstAction(ioc: ioc)),
            ActionCommand(.sortFoldersFirst, SortFoldersFirstAction(ioc: ioc)),
            ActionCommand(.splitPaneHorizontally, SplitPaneHorizontallyAction(ioc: ioc)),
            ActionCommand(.splitPaneVertically, SplitPaneVerticallyAction(ioc: ioc)),
            ActionCommand(.toggleAppTheme, ToggleAppThemeAction(ioc: ioc)),
            ActionCommand(.toggleCompactOverlay, ToggleCompactOverlayAction(ioc: ioc)),
            ActionCommand(.toggleDetailsPane, ToggleDetailsPaneAction(ioc: ioc)),
            ActionCommand(.toggleDotFilesSetting, ToggleDotFilesSettingAction(ioc: ioc)),
            ActionCommand(.toggleDualPane, ToggleDualPaneAction(ioc: ioc)),
            ActionCommand(.toggleFilterHeader, ToggleFilterHeaderAction(ioc: ioc)),
            ActionCommand(.toggleFullScreen, ToggleFullScreenAction(ioc: ioc)),
            ActionCommand(.toggleGroupByDateUnit, ToggleGroupByDateUnitAction(ioc: ioc)),
            ActionCommand(.toggleGroupDirection, ToggleGroupDirectionAction(ioc: ioc)),
            ActionCommand(.toggleInfoPane, ToggleInfoPaneAction(ioc: ioc)),
            ActionCommand(.togglePreviewPane, TogglePreviewPaneAction(ioc: ioc)),
            ActionCommand(.toggleSelect, ToggleSelectAction(ioc: ioc)),
            ActionCommand(.toggleShelfPane, ToggleShelfPaneAction(ioc: ioc)),
            ActionCommand(.toggleShowFileExtensions, ToggleShowFileExtensionsAction(ioc: ioc)),
            ActionCommand(.toggleShowHiddenItems, ToggleShowHiddenItemsAction(ioc: ioc)),
            ActionCommand(.toggleSidebar, ToggleSidebarAction(ioc: ioc)),
            ActionCommand(.toggleSortDirection, ToggleSortDirectionAction(ioc: ioc)),
            ActionCommand(.toggleToolbar, ToggleToolbarAction(ioc: ioc)),
            ActionCommand(.undo, UndoAction(ioc: ioc)),
            ActionCommand(.unpinFolderFromSidebar, UnpinFolderFromSidebarAction(ioc: ioc)),
        ]
    }
}
