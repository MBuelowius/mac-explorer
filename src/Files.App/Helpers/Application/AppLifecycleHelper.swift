// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesStorage

@MainActor
enum AppLifecycleHelper {
    @discardableResult
    static func configureHost(
        ioc: Ioc = .default,
        directory: URL = ServerSettingsDatabase.settingsDirectory
    ) -> Ioc {
        let userSettings = UserSettingsService(directory: directory, ioc: ioc)
        let context = userSettings.getSharingContext()

        ioc.register(IUserSettingsService.self, userSettings)
        let appearanceSettings = AppearanceSettingsService(sharingContext: context)
        let generalSettings = GeneralSettingsService(sharingContext: context)
        let foldersSettings = FoldersSettingsService(sharingContext: context)
        let fileTagsSettings = FileTagsSettingsService(directory: directory)
        ioc.register(IAppearanceSettingsService.self, appearanceSettings)
        ioc.register(IGeneralSettingsService.self, generalSettings)
        ioc.register(IFoldersSettingsService.self, foldersSettings)
        ioc.register(IDevToolsSettingsService.self, DevToolsSettingsService(sharingContext: context))
        ioc.register(IApplicationSettingsService.self, ApplicationSettingsService(sharingContext: context))
        ioc.register(IInfoPaneSettingsService.self, InfoPaneSettingsService(sharingContext: context))
        ioc.register(ILayoutSettingsService.self, LayoutSettingsService(sharingContext: context))
        ioc.register(IAppSettingsService.self, AppSettingsService(sharingContext: context))
        ioc.register(IActionsSettingsService.self, ActionsSettingsService(sharingContext: context))
        ioc.register(IFileTagsSettingsService.self, fileTagsSettings)

        let storage = MacOSStorageService()
        let trash = StorageTrashBinService(directory: directory)
        let history = StorageHistoryWrapper()
        let removableDrives = RemovableDrivesService()
        let dateFormatters = DateTimeFormatterFactory()
        let sizes = UserSizeProvider(settings: foldersSettings)
        ioc.register(IStorageService.self, storage)
        ioc.register(IQuickAccessService.self, factory: { QuickAccessService(settings: generalSettings) })
        ioc.register(QuickAccessManager.self, factory: { [unowned ioc] in
            QuickAccessManager(quickAccessService: ioc.getRequiredService(IQuickAccessService.self))
        })
        ioc.register(IHomeFolder.self, factory: { [unowned ioc] in
            let quickAccess = ioc.getRequiredService(IQuickAccessService.self)
            return HomeFolder { await quickAccess.getPinnedFoldersAsync() }
        })
        ioc.register(IStorageTrashBinService.self, trash)
        // The Dock tile belongs to the running app, not to a test host.
        let statusCenter = StatusCenterViewModel(dockTile: ioc === Ioc.default ? NSApp?.dockTile : nil) { [weak ioc] result, elapsed in
            guard ioc === Ioc.default else { return }
            AppToastNotificationHelper.notifyFileOperation(result, elapsed: elapsed)
        }
        ioc.register(StatusCenterViewModel.self, statusCenter)
        let historyOperations = StorageHistoryOperations(trash: trash)
        ioc.register(StorageHistoryWrapper.self, history)
        ioc.register(StorageHistoryHelpers.self, StorageHistoryHelpers(storageHistoryOperations: historyOperations, historyWrapper: history))
        let filesystemHelpers = FilesystemHelpers(trash: trash, statusCenter: statusCenter, history: history, ioc: ioc)
        ioc.register(IFilesystemHelpers.self, filesystemHelpers)
        ioc.register(UIFilesystemHelpers.self, filesystemHelpers)
        ioc.register(TransferHelpers.self, filesystemHelpers)
        ioc.register(UIFilesystemShortcutHelpers.self, filesystemHelpers)
        ioc.register(IDialogService.self, factory: { DialogService() })
        ioc.register(ICommonDialogService.self, factory: { WindowsDialogService() })
        ioc.register(IAddItemService.self, factory: { AddItemService() })
        ioc.register(IStorageArchiveService.self, factory: { StorageArchiveService(filesystemHelpers: filesystemHelpers, statusCenter: statusCenter) })
        let git = LibGit2Service(statusCenter: statusCenter)
        ioc.register(IVersionControlService.self, git)
        ioc.register(GitHelpers.self, git)
        ioc.register(IWindowsRecentItemsService.self, factory: { WindowsRecentItemsService(settings: generalSettings, trash: trash) })
        ioc.register(RecycleBinLocationItem.self, factory: { RecycleBinLocationItem(trash: trash) })
        ioc.register(IRemovableDrivesService.self, removableDrives)
        ioc.register(INetworkService.self, NetworkService(watcher: removableDrives.createWatcher()))
        ioc.register(DrivesViewModel.self, DrivesViewModel(removableDrivesService: removableDrives, folderSizeProvider: sizes))
        ioc.register(IDateTimeFormatterFactory.self, dateFormatters)
        ioc.register(IDateTimeFormatter.self, factory: { UserDateTimeFormatter(settings: generalSettings, factory: dateFormatters) })
        ioc.register(ISizeProvider.self, sizes)
        ioc.register(IFileTagsService.self, FileTagsService(settings: fileTagsSettings, storage: storage, trash: trash))
        ioc.register(FileTagsManager.self, FileTagsManager(settings: fileTagsSettings))
        ioc.register(IThreadingService.self, ThreadingService())
        ioc.register(ILocalizationService.self, LocalizationService())
        ioc.register(IAppThemeModeService.self, factory: { AppThemeModeService(settings: appearanceSettings) })
        ioc.register(IResourcesService.self, ResourcesService(appearance: appearanceSettings, general: generalSettings))
        let multiPanes = MultiPanesContext()
        ioc.register(IMultiPanesContext.self, multiPanes)
        ioc.register(IWindowContext.self, WindowContext(settingsFileURL: directory.appending(path: "user_settings.json")))
        ioc.register(IMultitaskingContext.self, MultitaskingContext())
        ioc.register(IContentPageContext.self, ContentPageContext(context: multiPanes, ioc: ioc))
        ioc.register(IDisplayPageContext.self, DisplayPageContext(
            context: multiPanes, settings: ioc.getRequiredService(ILayoutSettingsService.self)
        ))
        ioc.register(IHomePageContext.self, factory: { [unowned ioc] in
            HomePageContext(homeFolder: ioc.getRequiredService(IHomeFolder.self))
        })
        ioc.register(IShelfContext.self, ShelfContext())
        ioc.register(ShelfViewModel.self, ShelfViewModel())
        ioc.register(ISidebarContext.self, factory: { [unowned ioc] in
            SidebarContext(quickAccess: ioc.getRequiredService(IQuickAccessService.self))
        })
        ioc.register(ITagsContext.self, TagsContext())
        ioc.register(ICommandManager.self, factory: { [unowned ioc] in CommandManager(ioc: ioc) })
        ioc.register(IModifiableCommandManager.self, factory: { [unowned ioc] in
            ModifiableCommandManager(commands: ioc.getRequiredService(ICommandManager.self))
        })
        BaseShellPage.pageInitializers[.home] = HomePage.init
        BaseShellPage.pageInitializers[.releaseNotes] = ReleaseNotesPage.init
        BaseShellPage.pageInitializers[.details] = { DetailsLayoutPage($0) }
        BaseShellPage.pageInitializers[.grid] = { GridLayoutPage($0) }
        BaseShellPage.pageInitializers[.columns] = { ColumnsLayoutPage($0) }
        BaseShellPage.pageInitializers[.column] = { ColumnLayoutPage($0) }
        BaseShellPage.pageInitializers[.settings] = { SettingsPage($0) }
        ioc.register(DetailsLayoutPageCommands.self, DetailsLayoutPageCommandService())
        ioc.register(NavigationHelpers.self, MacOSNavigationHelpers())
        ioc.register(IPreviewPopupService.self, PreviewPopupService())
        ioc.register(ShareItemHelpers.self, MacOSShareItemHelpers())
        ioc.register(FilePropertiesHelpers.self, MacOSFilePropertiesHelpers())
        ioc.register(IStorageSecurityService.self, StorageSecurityService())
        ioc.register(ToolbarCustomizationDialog.self, MacOSToolbarCustomizationDialog())
        return ioc
    }
}
