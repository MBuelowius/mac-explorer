// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesStorage

@MainActor
class BaseShellPage: NSView, IShellPage {
    enum PageType: String {
        case home = "HomePage"
        case details = "DetailsLayoutPage"
        case grid = "GridLayoutPage"
        case columns = "ColumnsLayoutPage"
        case column = "ColumnLayoutPage"
        case releaseNotes = "ReleaseNotesPage"
        case settings = "SettingsPage"
    }

    struct NavigationArguments {
        let navPathParam: String
        let associatedTabInstance: BaseShellPage
        let searchQuery: String?
        let selectItem: String?
    }

    // macOS: WinUI Frame.Navigate(Type, args) -> registered AppKit view initializers with navigation arguments.
    static var pageInitializers: [PageType: (NavigationArguments) -> NSView] = [:]
    let itemDisplayFrame = NSView()
    private(set) var currentPageType: PageType?
    private var displayedLocation: ShellViewModel.Location?
    private var displayedLayout: LayoutTypes?
    private let layoutPreferences: LayoutPreferencesManager
    let shellViewModel: ShellViewModel
    let propertyChanged = PassthroughSubject<String, Never>()
    let contentChanged = PassthroughSubject<Void, Never>()
    weak var owner: ShellPanesPage?
    var paneHolder: (any IShellPanesPage)? { owner }
    private var isRequestingFTPCredentials = false
    private var changes: Set<AnyCancellable> = []
    private var layoutByPath: [String: LayoutTypes] = [:]
    var isRenamingItem = false { didSet { propertyChanged.send("isRenamingItem") } }
    private(set) var gitBranchName: String?
    private(set) var gitHead: BranchItem?
    private var gitFetch: Task<Void, Never>?

    init(history: NavigationHistory<ShellViewModel.Location>, layouts: [String: LayoutTypes] = [:]) {
        shellViewModel = ShellViewModel(history: history)
        layoutPreferences = LayoutPreferencesManager(settings: Ioc.default.getRequiredService(ILayoutSettingsService.self))
        layoutByPath = layouts
        super.init(frame: .zero)
        shellViewModel.propertyChanged.sink { [weak self] key in
            guard let self else { return }
            if key == "adaptiveLayout", layoutType == .adaptive { navigateContentFrame() }
            if key == "gitDirectory" { gitDirectoryChanged() }
            propertyChanged.send(key)
        }.store(in: &changes)
        // macOS: upstream's GitDirectoryUpdated comes from a watcher on .git; here the head is read again whenever a
        // git action ends, which covers the app's own checkouts, pulls and fetches.
        Ioc.default.getService(IVersionControlService.self)?.isExecutingGitActionChanged.sink { [weak self] in
            guard let self, Ioc.default.getService(IVersionControlService.self)?.isExecutingGitAction == false else { return }
            Task { await self.updateGitHead() }
        }.store(in: &changes)
        shellViewModel.contentChanged.sink { [weak self] in
            self?.loadLayoutPreferences()
            self?.navigateContentFrame()
            self?.contentChanged.send()
        }.store(in: &changes)
        Ioc.default.getRequiredService(ILayoutSettingsService.self).propertyChanged.sink { [weak self] name in
            guard let self else { return }
            guard ["FolderLayoutPreferences", "SyncFolderPreferencesAcrossDirectories", "DefaultLayoutMode", "DefaultSortOption", "DefaultSortColumnId",
                   "DefaultDirectorySortDirection", "DefaultSortDirectoriesAlongsideFiles", "DefaultSortFilesFirst",
                   "DefaultGroupOption", "DefaultGroupColumnId", "DefaultDirectoryGroupDirection", "DefaultGroupByDateUnit"].contains(name) else { return }
            loadLayoutPreferences()
            navigateContentFrame()
        }.store(in: &changes)
        loadLayoutPreferences()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // A new repository is fetched in the background once, as upstream does on DirectoryInfoUpdated.
    private func gitDirectoryChanged() {
        gitFetch?.cancel()
        Task { await updateGitHead() }
        guard let path = gitRepositoryPath, let git = Ioc.default.getService(IVersionControlService.self) else { return }
        gitFetch = Task { await git.fetchOriginAsync(path, reportProgress: false) }
    }

    func updateGitHead() async {
        let repository = gitRepositoryPath
        let head = await Ioc.default.getService(IVersionControlService.self)?.getRepositoryHead(repository)
        guard gitRepositoryPath == repository else { return }
        gitHead = head
        gitBranchName = gitHead?.name
        propertyChanged.send("gitBranchName")
    }

    var pageType: ContentPageTypes { shellViewModel.location.type }
    var pageLayoutType: LayoutTypes {
        switch pageType {
        case .none, .home, .releaseNotes, .settings: .none
        default: displayedLayoutType
        }
    }

    var layoutType: LayoutTypes {
        get {
            if let layout = layoutByPath[shellViewModel.location.path] { return layout }
            if let path = activeFolderPath {
                return Self.layoutType(for: layoutPreferences.preferences(for: path).layoutMode)
            }
            switch Ioc.default.getRequiredService(ILayoutSettingsService.self).defaultLayoutMode {
            case .detailsView: return .details
            case .listView: return .list
            case .cardsView: return .cards
            case .gridView: return .grid
            case .columnView: return .columns
            case .adaptive: return .adaptive
            }
        }
        set {
            guard layoutType != newValue else { return }
            if let path = activeFolderPath {
                layoutByPath.removeValue(forKey: path)
                layoutPreferences.update(for: path) { $0.layoutMode = Self.folderLayoutMode(for: newValue) }
            } else {
                layoutByPath[shellViewModel.location.path] = newValue
            }
            navigateContentFrame()
            propertyChanged.send("layoutType")
        }
    }

    var displayedLayoutType: LayoutTypes {
        if isColumnView { return .columns }
        let requested = layoutType
        if requested == .adaptive { return shellViewModel.adaptiveLayout }
        if requested == .columns && ([.searchResults, .recycleBin].contains(pageType) || workingDirectory == nil) { return .details }
        return requested
    }

    var folder: ListedItem? { shellViewModel.folder }
    var workingDirectory: String? { shellViewModel.workingDirectory }
    var hasItem: Bool { !listedItems.isEmpty }
    var listedItems: [ListedItem] { shellViewModel.listedItems }
    var selectedItems: [ListedItem] { shellViewModel.selectedItems }
    var canRefresh: Bool { currentPageType == .home || shellViewModel.canRefresh }
    var canNavigateBackward: Bool { shellViewModel.canNavigateBackward }
    var canNavigateForward: Bool { shellViewModel.canNavigateForward }
    var canNavigateToParent: Bool { shellViewModel.canNavigateToParent }
    var isGitRepository: Bool { gitRepositoryPath != nil }
    var gitRepositoryPath: String? { shellViewModel.isValidGitDirectory ? shellViewModel.gitDirectory : nil }
    var solutionFilePath: String? { nil }
    var isCurrentPane: Bool { owner?.activePaneOrColumn === self && window?.isKeyWindow == true }
    var isColumnView: Bool { self is ColumnShellPage }
    var canToggleSelection: Bool {
        guard let responder = window?.firstResponder as? NSView, !(responder is NSTextView) else { return false }
        return responder === self || responder.isDescendant(of: itemDisplayFrame)
    }
    var storageHistoryHelpers: StorageHistoryHelpers? { Ioc.default.getService(StorageHistoryHelpers.self) }

    var sortOption: SortOption {
        get { shellViewModel.sortOption }
        set {
            guard sortOption != newValue else { return }
            shellViewModel.sortOption = newValue
            saveLayoutPreference { $0.sortOption = newValue }
        }
    }
    var sortDirection: SortDirection {
        get { shellViewModel.sortDirection }
        set {
            guard sortDirection != newValue else { return }
            shellViewModel.sortDirection = newValue
            saveLayoutPreference { $0.sortDirection = newValue }
        }
    }
    var groupOption: GroupOption {
        get { shellViewModel.groupOption }
        set {
            guard groupOption != newValue else { return }
            shellViewModel.groupOption = newValue
            saveLayoutPreference { $0.groupOption = newValue }
        }
    }
    var groupDirection: SortDirection {
        get { shellViewModel.groupDirection }
        set {
            guard groupDirection != newValue else { return }
            shellViewModel.groupDirection = newValue
            saveLayoutPreference { $0.groupDirection = newValue }
        }
    }
    var groupByDateUnit: GroupByDateUnit {
        get { shellViewModel.groupByDateUnit }
        set {
            guard groupByDateUnit != newValue else { return }
            shellViewModel.groupByDateUnit = newValue
            saveLayoutPreference { $0.groupByDateUnit = newValue }
        }
    }
    var sortDirectoriesAlongsideFiles: Bool {
        get { shellViewModel.sortDirectoriesAlongsideFiles }
        set {
            guard sortDirectoriesAlongsideFiles != newValue else { return }
            shellViewModel.sortDirectoriesAlongsideFiles = newValue
            saveLayoutPreference { $0.sortDirectoriesAlongsideFiles = newValue }
        }
    }
    var sortFilesFirst: Bool {
        get { shellViewModel.sortFilesFirst }
        set {
            guard sortFilesFirst != newValue else { return }
            shellViewModel.sortFilesFirst = newValue
            saveLayoutPreference { $0.sortFilesFirst = newValue }
        }
    }

    private var activeFolderPath: String? {
        switch pageType {
        case .folder, .cloudDrive: shellViewModel.workingDirectory
        default: nil
        }
    }

    private func loadLayoutPreferences() {
        guard let path = activeFolderPath else { return }
        let value = layoutPreferences.preferences(for: path)
        shellViewModel.sortOption = value.sortOption
        shellViewModel.sortDirection = value.sortDirection
        shellViewModel.sortDirectoriesAlongsideFiles = value.sortDirectoriesAlongsideFiles
        shellViewModel.sortFilesFirst = value.sortFilesFirst
        shellViewModel.groupOption = value.groupOption
        shellViewModel.groupDirection = value.groupDirection
        shellViewModel.groupByDateUnit = value.groupByDateUnit
    }

    private func saveLayoutPreference(_ change: (inout FolderLayoutPreferences) -> Void) {
        guard let path = activeFolderPath else { return }
        layoutPreferences.update(for: path, change)
    }

    private static func layoutType(for mode: FolderLayoutModes) -> LayoutTypes {
        switch mode {
        case .detailsView: .details
        case .listView: .list
        case .cardsView: .cards
        case .gridView: .grid
        case .columnView: .columns
        case .adaptive: .adaptive
        }
    }

    private static func folderLayoutMode(for layout: LayoutTypes) -> FolderLayoutModes {
        switch layout {
        case .details: .detailsView
        case .list: .listView
        case .cards: .cardsView
        case .grid: .gridView
        case .columns: .columnView
        case .adaptive, .none: .adaptive
        }
    }

    func whenIsCurrent() async { await shellViewModel.loadTask?.value }
    func refreshIfNoWatcherExistsAsync() async { await shellViewModel.refreshIfNoWatcherExistsAsync() }
    func refreshClick() async {
        if let home = itemDisplayFrame.subviews.first as? HomePage {
            await home.refreshWidgets()
            return
        }
        shellViewModel.refreshItems()
        await requestFTPCredentialsIfNeeded()
    }

    func requestFTPCredentialsIfNeeded() async {
        let location = shellViewModel.location
        await shellViewModel.loadTask?.value
        guard shellViewModel.location == location, location.type == .ftp,
              shellViewModel.loadError as? FTPDirectory.Failure == .authenticationRequired,
              !isRequestingFTPCredentials, isCurrentPane, let window, window.attachedSheet == nil else { return }

        let user = NSTextField(frame: .zero)
        user.placeholderString = "CredentialDialogUserName.PlaceholderText".getLocalizedResource()
        user.setAccessibilityLabel(user.placeholderString)
        let password = NSSecureTextField(frame: .zero)
        password.placeholderString = "Password".getLocalizedResource()
        password.setAccessibilityLabel(password.placeholderString)
        let fields = NSStackView(views: [user, password])
        fields.orientation = .vertical
        fields.alignment = .leading
        for field in [user, password] { field.widthAnchor.constraint(equalToConstant: 240).isActive = true }
        let alert = NSAlert()
        alert.messageText = "AskCredentialDialog.Title".getLocalizedResource()
        alert.informativeText = FTPAddress(location.path)?.endpoint ?? ""
        alert.accessoryView = fields
        alert.addButton(withTitle: "MacOS.Connect".getLocalizedResource())
        alert.addButton(withTitle: "Cancel".getLocalizedResource())
        alert.window.initialFirstResponder = user

        isRequestingFTPCredentials = true
        defer { isRequestingFTPCredentials = false }
        let response = await withCheckedContinuation { continuation in
            alert.beginSheetModal(for: window) { continuation.resume(returning: $0) }
        }
        guard response == .alertFirstButtonReturn, shellViewModel.location == location,
              let credentials = FTPAddress.Credentials(user: user.stringValue, password: password.stringValue) else { return }
        shellViewModel.retryFTP(with: credentials)
        await shellViewModel.loadTask?.value
    }

    func backClick() { shellViewModel.backClick() }
    func forwardClick() { shellViewModel.forwardClick() }
    func upClick() {
        if displayedLayoutType == .columns, let directory = workingDirectory,
           let parent = URL(fileURLWithPath: directory).navigationParent {
            navigateToPath(parent.path)
        } else {
            let previous = workingDirectory
            shellViewModel.upClick()
            if let previous, Ioc.default.getRequiredService(IFoldersSettingsService.self).scrollToPreviousFolderWhenNavigatingUp {
                // The listing enumerates the real path, so /tmp items are /private/tmp. Selecting scrolls the item into view.
                Task { await selectItem(URL(fileURLWithPath: previous).realPath) }
            }
        }
    }

    func updatePathUIToWorkingDirectoryAsync(_ newWorkingDir: String?, singleItemOverride: String?) async {
        if let newWorkingDir { navigateToPath(newWorkingDir) }
        if let singleItemOverride { await selectItem(singleItemOverride) }
    }

    func navigateToPath(_ path: String) {
        guard let location = ShellViewModel.location(for: path, relativeTo: pageType == .zipFolder ? shellViewModel.location.path : workingDirectory) else { return }
        if displayedLayoutType == .columns, [.folder, .cloudDrive].contains(location.type), location.path.hasPrefix("/") {
            layoutByPath[location.path] = .columns
        }
        shellViewModel.navigate(to: location)
    }

    func navigateHome() { shellViewModel.navigate(to: .home) }
    func navigateToReleaseNotes() { shellViewModel.navigate(to: .init(path: "ReleaseNotes", type: .releaseNotes)) }
    func navigateToSettings(_ selectItem: String?) {
        shellViewModel.navigate(to: .init(path: "Settings", type: .settings, settingsItem: selectItem))
    }
    func removeLastPageFromBackStack() { shellViewModel.removeLastPageFromBackStack() }
    func resetNavigationStackLayoutMode() {
        layoutByPath.removeAll()
        navigateContentFrame()
        propertyChanged.send("layoutType")
    }

    func submitSearch(_ query: String) {
        guard let workingDirectory, !query.isEmpty else { return }
        shellViewModel.navigate(to: .init(path: workingDirectory, type: .searchResults, query: query))
    }
    func focusSearch() { owner?.navigationToolbar?.focusSearch() }
    func editPath(initialText: String?) { owner?.navigationToolbar?.editPath(initialText: initialText) }
    func focusFilterHeader() {}
    func openCommandPalette() { owner?.navigationToolbar?.openCommandPalette() }
    func clearSelection() { shellViewModel.setSelection([]) }
    func invertSelection() {
        shellViewModel.setSelection(Set(listedItems.compactMap(\.itemPath)).subtracting(selectedItems.compactMap(\.itemPath)))
    }
    func selectAllItems() { shellViewModel.setSelection(Set(listedItems.compactMap(\.itemPath))) }
    func toggleSelection() { selectedItems.isEmpty ? selectAllItems() : clearSelection() }
    func startRename() { (itemDisplayFrame.subviews.first as? any IBaseLayoutPage)?.startRename() }
    func selectItem(_ path: String) async {
        if let columns = itemDisplayFrame.subviews.first as? ColumnsLayoutPage {
            await columns.selectItem(path)
            return
        }
        let location = shellViewModel.location
        await shellViewModel.loadTask?.value
        if shellViewModel.location == location { shellViewModel.setSelection([path]) }
    }
    func refreshTagGroups() async { await refreshClick() }
    func updateOpenTabsPreferences() { navigateContentFrame() }

    override var acceptsFirstResponder: Bool { true }
    override func becomeFirstResponder() -> Bool {
        owner?.activate(self)
        return true
    }

    func contentPageType() -> PageType {
        switch pageType {
        case .home: .home
        case .releaseNotes: .releaseNotes
        case .settings: .settings
        default:
            if isColumnView { .column }
            else {
                switch displayedLayoutType {
                case .details, .none, .adaptive: .details
                case .list, .cards, .grid: .grid
                case .columns: .columns
                }
            }
        }
    }

    func navigateContentFrame() {
        let type = contentPageType()
        let location = shellViewModel.location
        let layout = displayedLayoutType
        guard currentPageType != type || displayedLocation != location || displayedLayout != layout else { return }
        if type == .columns, let columns = itemDisplayFrame.subviews.first as? ColumnsLayoutPage {
            displayedLocation = location
            columns.navigate(to: location.path)
            return
        }
        let restoreFocus = (window?.firstResponder as? NSView).map { $0 === self || $0.isDescendant(of: itemDisplayFrame) } == true
        if let active = owner?.activePaneOrColumn as? ColumnShellPage, active.parentShellPageInstance === self {
            owner?.activate(self)
        }
        if isRenamingItem { isRenamingItem = false }
        currentPageType = type
        displayedLocation = location
        displayedLayout = layout
        itemDisplayFrame.subviews.forEach { $0.removeFromSuperview() }
        if let create = Self.pageInitializers[type] {
            let view = create(.init(
                navPathParam: location.path, associatedTabInstance: self,
                searchQuery: location.query, selectItem: location.settingsItem
            ))
            itemDisplayFrame.fill(with: view)
            if restoreFocus { (view as? any IBaseLayoutPage)?.focusItems() }
        }
    }

    func duplicate() -> ModernShellPage {
        let page = ModernShellPage(history: shellViewModel.history, layouts: layoutByPath)
        page.sortOption = sortOption
        page.sortDirection = sortDirection
        page.groupOption = groupOption
        page.groupDirection = groupDirection
        page.groupByDateUnit = groupByDateUnit
        page.sortDirectoriesAlongsideFiles = sortDirectoriesAlongsideFiles
        page.sortFilesFirst = sortFilesFirst
        return page
    }
}
