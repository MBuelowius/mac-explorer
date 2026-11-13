import AppKit
import ExplorerCore
import QuickLookUI
import Darwin
import UniformTypeIdentifiers

@MainActor
final class ExplorerWindow: NSWindowController, NSWindowDelegate,
    NSSearchFieldDelegate, NSMenuItemValidation,
    @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    let address = AddressBar(frame: .zero)
    let browser: FileBrowser
    let scopedTagSearch: ScopedTagSearchController
    private let primaryContent = NSViewController()
    private let scopedTagQueryFactory: ScopedTagSearchController.QueryFactory
    private let standardLocations: @MainActor () -> [(String, URL)]
    var scopedTagDirectoryPicker: ScopedTagSearchController.DirectoryPicker
    var fileCommandSheet: (NSAlert, NSWindow, @escaping @MainActor (NSApplication.ModalResponse) -> Void) -> Void = { alert, window, completion in
        alert.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { completion(response) }
        }
    }
    var fileApplicationPicker: (NSButton, NSWindow, @escaping @MainActor (NSApplication.ModalResponse, URL?) -> Void) -> Void = { always, window, completion in
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = "Open"
        panel.title = "Choose an Application"
        panel.accessoryView = always
        panel.beginSheetModal(for: window) { response in
            MainActor.assumeIsolated { completion(response, panel.url) }
        }
    }
    var fileApplicationOpen: ([URL], URL, @escaping @MainActor @Sendable ((any Error)?) -> Void) -> Void = { urls, application, completion in
        NSWorkspace.shared.open(urls, withApplicationAt: application, configuration: .init()) { _, error in
            Task { @MainActor in completion(error) }
        }
    }
    var fileApplicationSetDefault: (URL, URL, @escaping @MainActor @Sendable ((any Error)?) -> Void) -> Void = { application, file, completion in
        NSWorkspace.shared.setDefaultApplication(at: application, toOpenContentTypeOfFileAt: file) { error in
            Task { @MainActor in completion(error) }
        }
    }
    var fileApplicationErrorSheet: @MainActor @Sendable (Error, NSWindow) -> Void = { error, window in
        NSAlert(error: error).beginSheetModal(for: window)
    }
    var fileApplicationErrorAppModal: @MainActor @Sendable (Error) -> Void = { error in
        _ = NSAlert(error: error).runModal()
    }

    static func routeFileApplicationError(_ error: Error, owner: ExplorerWindow?, capturedWindow: NSWindow?,
        sheet: @MainActor @Sendable (Error, NSWindow) -> Void,
        appModal: @MainActor @Sendable (Error) -> Void) {
        if owner?.isClosed == false, let capturedWindow {
            sheet(error, capturedWindow)
        } else {
            appModal(error)
        }
    }

    private let finderDispatch: ([URL]) -> Void
    private(set) var navigationIdentity = UUID()
    private(set) var isClosed = false
    let sidebar = FolderTree()
    let inspector: FileInspector
    private var inspectorCollapseObservation: NSKeyValueObservation?
    let filePreview: FilePreviewPane
    private var previewCollapseObservation: NSKeyValueObservation?
    private var previewPaneItem: NSSplitViewItem!
    private var propertiesWindows: [URL: FilePropertiesWindowController] = [:]
    private var paneDropIndicator: NSView?
    let splits = NSSplitViewController()
    let paneSplit = NSSplitViewController()
    private let paneChrome = NSViewController()
    private var commandBar: FilesCommandBar!
    private var commandBarHeight: NSLayoutConstraint!
    let restorationNotice = NSTextField(wrappingLabelWithString: "")
    private var restorationNoticeHeight: NSLayoutConstraint!
    private var navigationExtras: [NSView] = []
    private var compactPresentation: (collapsed: [Bool], companionCollapsed: Bool?, companionCanCollapse: Bool?, secondaryActive: Bool)?
    var isCompactOverlay: Bool { (window as? FilesWindow)?.isCompactOverlay == true }
    var companion: CompanionPane?
    private var isDeliveringPrimarySelection = false
    var secondaryIsActive = false {
        didSet {
            if oldValue != secondaryIsActive {
                sidebar.cancelPendingNavigation()
                synchronizeSidebarSelection()
                if commandRoute.scopedTag != nil { clearFilePresentation() }
                else {
                    synchronizeInspectorSelection()
                    // Selection callbacks finish their own Preview update after activation.
                    if !isClosed, !previewPaneItem.isCollapsed, !isDeliveringPrimarySelection,
                       companion?.isDeliveringSelection != true { filePreview.updateSelection(commandSelection) }
                    if !isDeliveringPrimarySelection, companion?.isDeliveringSelection != true {
                        followQuickLookSelection()
                    }
                }
            }
        }
    }
    private var primaryTagSelectionActive = false
    var commandBrowser: FileBrowser { secondaryIsActive ? companion?.browser ?? browser : browser }
    var commandLocation: URL? { secondaryIsActive ? companion?.location : history.current }
    var commandRoute: NavigationHistory.Location { secondaryIsActive ? companion?.route ?? history.location : history.location }
    var fileCommandsAllowed: Bool { !isClosed && commandRoute.scopedTag == nil }
    var commandSelection: [FileEntry] { fileCommandsAllowed ? commandBrowser.selected : [] }
    var commandIdentity: UUID { secondaryIsActive ? companion?.navigationIdentity ?? navigationIdentity : navigationIdentity }
    func isCurrentCommand(_ identity: UUID) -> Bool { fileCommandsAllowed && commandIdentity == identity }
    private(set) var tagPreparationTasks: [UUID: Task<Void, Never>] = [:]
    private var tagPreparationIdentity = UUID()
    private var tagEditor: (id: UUID, alert: NSAlert)?

    func captureTagEditOrigin(requireSelection: Bool = true) -> TagEditOrigin? {
        guard fileCommandsAllowed, let root = commandLocation, let originatingWindow = window,
              (!requireSelection || !commandSelection.isEmpty), commandBrowser.acceptedColumnFolder == root.standardizedFileURL,
              !commandBrowser.isSuspended, !commandBrowser.showingHome else { return nil }
        let secondary = secondaryIsActive
        let pane = secondary ? companion : nil
        let owner = commandBrowser
        guard let epoch = owner.detailsTagActionEpoch,
              (secondary ? pane?.hasPendingListingRequest == false : pendingListingRequest == nil) else { return nil }
        let navigation = commandIdentity
        let urls = commandSelection.map(\.url)
        let windowID = id
        return TagEditOrigin(windowID: windowID, navigationID: navigation, paneID: ObjectIdentifier(owner),
            targetURLs: urls, root: root, excludedRoots: application.cloudDrives.map(\.url),
            isCurrent: { [weak self, weak pane, weak owner, weak originatingWindow] in
                guard let self, let owner, let originatingWindow, self.window === originatingWindow,
                      !self.isClosed, self.id == windowID,
                      owner.detailsTagActionEpoch == epoch, !owner.isSuspended, !owner.showingHome,
                      owner.selected.map(\.url) == urls else { return false }
                if secondary {
                    guard let pane, self.companion === pane, !pane.isClosed else { return false }
                    return !pane.hasPendingListingRequest && pane.navigationIdentity == navigation && pane.route == .folder(root) && pane.canEditDetailsColumns
                }
                return self.browser === owner && self.navigationIdentity == navigation &&
                    self.history.location == .folder(root) && self.pendingListingRequest == nil
            })
    }

    private func captureDetailsTagRemoval(folder: URL, listing: UUID, pane: CompanionPane? = nil)
        -> ((DetailsTagRemovalRequest) -> Void)? {
        let owner = pane?.browser ?? browser
        let secondary = pane != nil
        let eligible: @MainActor () -> Bool = { [weak self, weak pane] in
            guard let self else { return false }
            if secondary {
                guard let pane, self.companion === pane else { return false }
                return pane.canActivateDetailsTag(folder: folder, listing: listing)
            }
            return self.canActivateDetailsTag(folder: folder, listing: listing)
        }
        guard eligible(), let originatingWindow = window else { return nil }
        let navigation = pane?.navigationIdentity ?? navigationIdentity
        let epoch = owner.detailsTagActionEpoch
        let windowID = id
        return { [weak self, weak pane, weak owner, weak originatingWindow] request in
            guard let self, let owner, let originatingWindow else { return }
            // Selection is a validity/presentation snapshot, never the mutation target.
            let selection = owner.selected.map(\.url)
            let origin = TagEditOrigin(windowID: windowID, navigationID: navigation,
                paneID: ObjectIdentifier(owner), targetURLs: [request.entry.url], root: folder,
                excludedRoots: self.application.cloudDrives.map(\.url), isCurrent: { [weak self, weak pane, weak owner, weak originatingWindow] in
                    guard let self, let owner, let originatingWindow,
                          self.window === originatingWindow, owner.view.window === originatingWindow, self.id == windowID,
                          owner.detailsTagActionEpoch == epoch, eligible(), request.isCurrent(), owner.selected.map(\.url) == selection else { return false }
                    return (secondary ? pane?.navigationIdentity : self.navigationIdentity) == navigation
                })
            guard origin.isCurrent() else { return }
            self.prepareTags(origin: origin) { [weak self] result in
                guard let self, origin.isCurrent() else { return }
                switch result {
                case .failure(let error): self.presentTagError(error)
                case .success(let session):
                    let changes: [TagChange]
                    do { changes = try session.removingExactName(request.tag.name) }
                    catch { self.presentTagError(error); return }
                    guard !changes.isEmpty else {
                        self.deliverDetailsTagRemovalOutcome(nil, origin: origin, success: "Tag already absent.")
                        return
                    }
                    guard origin.isCurrent() else { return }
                    if !self.application.applyTagEdit(session, changes: changes, completion: { [weak self] message in
                        self?.deliverDetailsTagRemovalOutcome(message, origin: origin, success: "Tag removed.")
                    }), origin.isCurrent() {
                        self.presentTagError(NSError(domain: "Tags", code: 1, userInfo: [NSLocalizedDescriptionKey:
                            "Another operation is running. Remove the tag again when it finishes."]))
                    }
                }
            }
        }
    }

    private func deliverDetailsTagRemovalOutcome(_ message: String?, origin: TagEditOrigin, success: String) {
        guard origin.isCurrent(), let originatingWindow = window else { return }
        if let message {
            presentTagError(NSError(domain: "Tags", code: 1, userInfo: [NSLocalizedDescriptionKey: message]))
        }
        guard origin.isCurrent() else { return }
        let owner: FileBrowser
        let delivery: Task<Void, Never>?
        let isCurrentRefresh: @MainActor () -> Bool
        if ObjectIdentifier(browser) == origin.paneID {
            owner = browser
            refresh(nil)
            let listing = generation
            let navigation = navigationIdentity
            browser.preserveDetailsTagSelectionPresentation(for: listing)
            delivery = listingTask
            isCurrentRefresh = { [weak self] in
                guard let self else { return false }
                return self.navigationIdentity == navigation && self.canActivateDetailsTag(folder: origin.root, listing: listing)
            }
        } else {
            guard let pane = companion, ObjectIdentifier(pane.browser) == origin.paneID else { return }
            owner = pane.browser
            isCurrentRefresh = pane.refreshAfterDetailsTagRemoval()
            delivery = pane.task
        }
        let selection = owner.selected.map(\.url)
        let request = UUID()
        tagPreparationTasks[request] = Task { [weak self, weak owner, weak originatingWindow] in
            defer { self?.tagPreparationTasks.removeValue(forKey: request) }
            await delivery?.value
            guard !Task.isCancelled, let self, let owner, let originatingWindow,
                  self.window === originatingWindow, owner.view.window === originatingWindow,
                  isCurrentRefresh(), owner.selected.map(\.url) == selection else { return }
            owner.status.stringValue = message ?? success
        }
    }

    func prepareTags(origin: TagEditOrigin,
                     stale: (@MainActor () -> Void)? = nil,
                     completion: @escaping @MainActor (Result<TagEditSession, any Error>) -> Void) {
        cancelTagPreparation()
        let request = UUID()
        tagPreparationIdentity = request
        let prepare = application.prepareTagEdit
        tagPreparationTasks[request] = Task { [weak self] in
            defer { self?.tagPreparationTasks.removeValue(forKey: request) }
            do {
                let session = try await prepare(origin.targetURLs, [origin.root], origin.excludedRoots)
                guard !Task.isCancelled, self?.tagPreparationIdentity == request else { return }
                guard origin.isCurrent() else { stale?(); return }
                guard session.snapshots.map(\.logicalURL) == origin.targetURLs else { return }
                completion(.success(session))
            } catch {
                guard !Task.isCancelled, self?.tagPreparationIdentity == request else { return }
                guard origin.isCurrent() else { stale?(); return }
                completion(.failure(error))
            }
        }
    }

    func cancelTagPreparation() {
        tagPreparationIdentity = UUID()
        tagPreparationTasks.values.forEach { $0.cancel() }
        if let alert = tagEditor?.alert, let parent = alert.window.sheetParent {
            parent.endSheet(alert.window, returnCode: .alertSecondButtonReturn)
            alert.window.orderOut(nil)
        }
        tagEditor = nil
    }

    func presentTagEditor(_ alert: NSAlert, origin: TagEditOrigin,
                          completion: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        guard origin.isCurrent(), let window else { return }
        let identity = UUID()
        tagEditor = (identity, alert)
        fileCommandSheet(alert, window) { [weak self] response in
            guard let self, self.tagEditor?.id == identity else { return }
            self.tagEditor = nil
            guard origin.isCurrent() else { return }
            completion(response)
        }
    }
    func drainTagPreparation() async {
        for task in Array(tagPreparationTasks.values) { await task.value }
    }

    func deliverTagOutcome(_ message: String?, origin: TagEditOrigin, success: String = "Tags saved.") {
        guard origin.isCurrent() else { return }
        let owner = ObjectIdentifier(browser) == origin.paneID ? browser : companion?.browser
        owner?.status.stringValue = message ?? success
        if let message { presentTagError(NSError(domain: "Tags", code: 1, userInfo: [NSLocalizedDescriptionKey: message])) }
        if ObjectIdentifier(browser) == origin.paneID { refresh(nil) }
        else { companion?.refresh() }
    }

    func presentTagError(_ error: any Error) {
        guard !isClosed, let window else { return }
        let alert = NSAlert()
        alert.messageText = "Tag operation could not finish"
        alert.informativeText = tagEditFailureMessage(error)
        fileCommandSheet(alert, window) { _ in }
    }

    var commandOptions: BrowseOptions {
        get { secondaryIsActive ? companion?.options ?? options : options }
        set { if secondaryIsActive, let companion { companion.options = newValue } else { options = newValue } }
    }
    let headerTabs = HeaderTabs(frame: NSRect(x: 0, y: 0, width: 1280, height: 40))
    var inspectorItem: NSSplitViewItem!
    var search: NSSearchToolbarItem!
    private var commandPalette: CommandPalette?
    private var layoutPopover: NSPopover?
    var history = NavigationHistory()
    var group = UUID()
    let id = UUID()
    var options = BrowseOptions()
    var readDirectory: DirectoryReadOperation
    private(set) var listingTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var generation = UUID()
    private var acceptedListingGeneration: UUID?
    private var pendingListingRequest: (token: UUID, destination: URL)?
    private var watcher: (any DispatchSourceFileSystemObject)?
    private var watcherGeneration = UUID()
    private var watcherLocation: URL?
    private var installedWatcherCallback: (@MainActor () -> Task<Void, Never>)?
    // This observes a resumed source and its real callback, not delivery of a native event.
    var watcherInstallation: (location: URL, generation: UUID, callback: @MainActor () -> Task<Void, Never>)? {
        guard let watcher, !watcher.isCancelled, let watcherLocation, let installedWatcherCallback else { return nil }
        return (watcherLocation, watcherGeneration, installedWatcherCallback)
    }
    var gitReader: @Sendable (URL) async throws -> GitSnapshot?
    private(set) var gitTask: Task<Void, Never>?
    private var gitRequestIdentity = UUID()
    private var gitTimer: Timer?
    private var selectAfterListing: [URL] = []
    private(set) var gitSnapshot: GitSnapshot?
    private var quickLookURLs: [URL] = []
    private let quickLookPanelAccess: QuickLookPanelAccess
    private var skipped = 0
    private(set) var loading = false
    private var cancelledPartialListing = false
    private var pendingLocation: URL?
    private let commitFactory: GitCommitDetails.Factory
    private let layoutDefaults: UserDefaults
    var application: ExplorerApp { NSApp.delegate as! ExplorerApp }
    var saved: SavedTab { SavedTab(path: history.location.scopedTag == nil ? (history.current ?? pendingLocation)?.path : nil, options: options, icons: browser.icons, group: group, companionPath: companion?.location?.path, viewMode: browser.viewMode.rawValue, iconGrouping: browser.iconGrouping.rawValue, iconSize: Double(browser.iconSize), companionViewMode: companion?.browser.viewMode.rawValue, companionOptions: companion?.options, companionIconSize: companion.map { Double($0.browser.iconSize) }, companionIconGrouping: companion?.browser.iconGrouping.rawValue, groupDirection: browser.groupDirection.rawValue, companionGroupDirection: companion?.browser.groupDirection.rawValue, paneVertical: paneSplit.splitView.isVertical, windowFrame: (window as? FilesWindow).map { NSStringFromRect($0.restorationFrame) }, groupDateUnit: browser.groupDateUnit.rawValue, companionGroupDateUnit: companion?.browser.groupDateUnit.rawValue, scopedTag: history.location.scopedTag, companionScopedTag: companion?.route.scopedTag, companionIsHome: companion?.route == .home ? true : nil) }

    init(saved: SavedTab? = nil, layoutDefaults: UserDefaults = .standard,
         gitReader: @escaping @Sendable (URL) async throws -> GitSnapshot? = { [repository = GitRepository()] in
             try await repository.inspect($0)
         },
         commitFactory: @escaping GitCommitDetails.Factory = { GitCommitDetails.make() },
         standardLocations: @escaping @MainActor () -> [(String, URL)] = { HomeLocations.standard },
         scopedTagQueryFactory: @escaping ScopedTagSearchController.QueryFactory = { TagMetadataQuery() },
         scopedTagDirectoryPicker: @escaping ScopedTagSearchController.DirectoryPicker = ScopedTagSearchController.pickDirectories,
         finderDispatch: @escaping ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) },
         quickLookPanelAccess: QuickLookPanelAccess = .native,
         readDirectory: @escaping DirectoryReadOperation = { [reader = DirectoryReader()] url, options, receive in
             try await reader.read(url, options: options, receive: receive)
         }) {
        self.quickLookPanelAccess = quickLookPanelAccess
        self.gitReader = gitReader
        self.commitFactory = commitFactory
        browser = FileBrowser(commitFactory: commitFactory)
        self.layoutDefaults = layoutDefaults
        inspector = FileInspector(dateTimeFormat: DateTimeFormat(defaults: layoutDefaults))
        filePreview = FilePreviewPane(dateTimeFormat: DateTimeFormat(defaults: layoutDefaults))
        self.readDirectory = readDirectory
        self.standardLocations = standardLocations
        self.scopedTagQueryFactory = scopedTagQueryFactory
        self.scopedTagDirectoryPicker = scopedTagDirectoryPicker
        self.finderDispatch = finderDispatch
        scopedTagSearch = ScopedTagSearchController(queryFactory: scopedTagQueryFactory, finderDispatch: finderDispatch)
        let window = FilesWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: window)
        sidebar.standardLocations = standardLocations
        browser.home.standardLocations = standardLocations
        window.title = "Home"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.toolbarStyle = .expanded
        window.tabbingMode = .disallowed
        window.tabbingIdentifier = "MacExplorer"
        window.minSize = NSSize(width: 900, height: 600)
        window.isReleasedWhenClosed = false
        splits.splitView.isVertical = true
        sidebar.favorites = application.favorites
        sidebar.cloudDrives = application.cloudDrives
        sidebar.volumes = application.volumes
        let sidebarItem = NSSplitViewItem(sidebarWithViewController: sidebar)
        sidebarItem.minimumThickness = 210
        sidebarItem.maximumThickness = 320
        sidebarItem.canCollapse = true
        sidebarItem.automaticallyAdjustsSafeAreaInsets = true
        splits.addSplitViewItem(sidebarItem)
        paneSplit.splitView.isVertical = true
        primaryContent.view = NSView()
        primaryContent.addChild(browser)
        primaryContent.addChild(scopedTagSearch)
        for child in [browser.view, scopedTagSearch.view] {
            child.translatesAutoresizingMaskIntoConstraints = false
            primaryContent.view.addSubview(child)
            NSLayoutConstraint.activate([
                child.leadingAnchor.constraint(equalTo: primaryContent.view.leadingAnchor), child.trailingAnchor.constraint(equalTo: primaryContent.view.trailingAnchor),
                child.topAnchor.constraint(equalTo: primaryContent.view.topAnchor), child.bottomAnchor.constraint(equalTo: primaryContent.view.bottomAnchor)
            ])
        }
        scopedTagSearch.view.isHidden = true
        scopedTagSearch.isCurrentRoute = { [weak self] scope in self?.history.location == .scopedTag(scope) && self?.isClosed == false }
        scopedTagSearch.isCurrentPane = { [weak self] in self?.secondaryIsActive == false && self?.isClosed == false }
        scopedTagSearch.activate = { [weak self] in
            guard let self else { return }
            self.secondaryIsActive = false
            self.validateCommands()
        }
        scopedTagSearch.refresh = { [weak self] in self?.refresh(nil) }
        browser.captureDetailsTagActivation = { [weak self] folder, listing in
            guard let self, self.canActivateDetailsTag(folder: folder, listing: listing) else { return nil }
            let identity = self.navigationIdentity
            let epoch = self.browser.detailsTagActionEpoch
            return { [weak self] tag in
                guard let self, self.navigationIdentity == identity, self.browser.detailsTagActionEpoch == epoch,
                      self.canActivateDetailsTag(folder: folder, listing: listing),
                      let scope = try? ScopedTagLocation(tag: tag.name, roots: [folder]) else { return }
                self.navigate(.scopedTag(scope))
            }
        }
        browser.captureDetailsTagRemoval = { [weak self] folder, listing in
            self?.captureDetailsTagRemoval(folder: folder, listing: listing)
        }
        browser.tagActivationChanged = { [weak self] in
            guard let self, self.commandBrowser === self.browser else { return }
            self.filePreview.refreshTagActivation()
        }
        filePreview.captureTagActivation = { [weak self] entry in
            self?.capturePreviewTagActivation(for: entry)
        }
        filePreview.captureTagEdit = { [weak self] entry in
            self?.capturePreviewTagEdit(for: entry)
        }
        let primary = NSSplitViewItem(viewController: primaryContent)
        primary.minimumThickness = 320
        paneSplit.addSplitViewItem(primary)
        paneChrome.view = NSView()
        paneChrome.addChild(paneSplit)
        commandBar = FilesCommandBar(target: self, newMenu: makeMenu("new"), sortMenu: makeMenu("sort"), filterMenu: makeMenu("filter"), viewMenu: makeMenu("view"), moreMenu: makeMenu("more"))
        commandBar.chooseLayout = { [weak self] anchor in self?.showLayoutPicker(anchor) }
        commandBar.translatesAutoresizingMaskIntoConstraints = false
        paneSplit.view.translatesAutoresizingMaskIntoConstraints = false
        paneChrome.view.addSubview(commandBar)
        paneChrome.view.addSubview(paneSplit.view)
        restorationNotice.translatesAutoresizingMaskIntoConstraints = false
        restorationNotice.isHidden = true
        restorationNotice.textColor = .secondaryLabelColor
        restorationNotice.font = .systemFont(ofSize: 12)
        restorationNoticeHeight = restorationNotice.heightAnchor.constraint(equalToConstant: 0)
        restorationNoticeHeight.isActive = true
        paneChrome.view.addSubview(restorationNotice)
        commandBarHeight = commandBar.heightAnchor.constraint(equalToConstant: 40)
        NSLayoutConstraint.activate([
            commandBar.leadingAnchor.constraint(equalTo: paneChrome.view.leadingAnchor, constant: 8),
            commandBar.trailingAnchor.constraint(equalTo: paneChrome.view.trailingAnchor, constant: -8),
            commandBar.topAnchor.constraint(equalTo: paneChrome.view.safeAreaLayoutGuide.topAnchor, constant: 4),
            commandBarHeight,
            restorationNotice.leadingAnchor.constraint(equalTo: paneChrome.view.leadingAnchor, constant: 12),
            restorationNotice.trailingAnchor.constraint(equalTo: paneChrome.view.trailingAnchor, constant: -12),
            restorationNotice.topAnchor.constraint(equalTo: commandBar.bottomAnchor, constant: 4),
            paneSplit.view.topAnchor.constraint(equalTo: restorationNotice.bottomAnchor, constant: 4),
            paneSplit.view.leadingAnchor.constraint(equalTo: paneChrome.view.leadingAnchor),
            paneSplit.view.trailingAnchor.constraint(equalTo: paneChrome.view.trailingAnchor),
            paneSplit.view.bottomAnchor.constraint(equalTo: paneChrome.view.bottomAnchor)
        ])
        let content = NSSplitViewItem(viewController: paneChrome)
        content.minimumThickness = 400
        splits.addSplitViewItem(content)
        inspectorItem = NSSplitViewItem(inspectorWithViewController: inspector)
        inspectorItem.minimumThickness = 250
        inspectorItem.maximumThickness = 340
        inspectorItem.canCollapse = true
        inspectorItem.isCollapsed = true
        splits.addSplitViewItem(inspectorItem)
        inspector.presentationAllowed = { [weak self] in
            guard let self else { return false }
            return !self.isClosed && !self.inspectorItem.isCollapsed
        }
        inspectorCollapseObservation = inspectorItem.observe(\.isCollapsed, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.inspector.synchronizeDateClock() }
        }
        previewPaneItem = NSSplitViewItem(inspectorWithViewController: filePreview)
        previewPaneItem.minimumThickness = 280
        previewPaneItem.maximumThickness = 440
        previewPaneItem.canCollapse = true
        previewPaneItem.isCollapsed = true
        previewPaneItem.automaticallyAdjustsSafeAreaInsets = true
        splits.addSplitViewItem(previewPaneItem)
        filePreview.presentationAllowed = { [weak self] in
            guard let self else { return false }
            return !self.isClosed && !self.previewPaneItem.isCollapsed
        }
        previewCollapseObservation = previewPaneItem.observe(\.isCollapsed, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.filePreview.refreshTagActivation()
                self?.filePreview.synchronizeDateClock()
            }
        }
        filePreview.onTagsChanged = { [weak self] _ in self?.refresh(nil); self?.companion?.refresh() }
        filePreview.onShowProperties = { [weak self] url in
            guard let self, self.fileCommandsAllowed, self.commandSelection.contains(where: { $0.url == url }) else { return }
            self.prepareProperties([url])
        }
        // MainPage.xaml separates TabControl, NavToolbar and the sidebar/content row.
        // Keeping them in one content hierarchy avoids titlebar accessory overlap.
        let shell = NSViewController()
        shell.view = NSView()
        shell.addChild(splits)
        search = NSSearchToolbarItem(itemIdentifier: .init("search"))
        let primarySearch = PaneSearchField()
        primarySearch.activate = { [weak self] in self?.secondaryIsActive = false; self?.validateCommands() }
        search.searchField = primarySearch
        search.searchField.placeholderString = "Search this folder"
        search.searchField.delegate = self
        search.searchField.sendsSearchStringImmediately = true
        search.searchField.setAccessibilityLabel("Search within the current folder")
        let sidebarToggle = NSButton(image: NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Toggle sidebar")!, target: self, action: #selector(toggleSidebar(_:)))
        sidebarToggle.setAccessibilityLabel("Toggle sidebar")
        sidebarToggle.toolTip = "Show or hide the sidebar"
        let activityToggle = NSButton(image: NSImage(systemSymbolName: "arrow.up.arrow.down", accessibilityDescription: "File Activity")!, target: application, action: #selector(ExplorerApp.showActivity(_:)))
        activityToggle.setAccessibilityLabel("File Activity")
        activityToggle.toolTip = "Show file activity"
        for button in [sidebarToggle, activityToggle] {
            button.bezelStyle = .glass
            button.borderShape = .circle
            button.controlSize = .regular
            button.imagePosition = .imageOnly
            button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
            NSLayoutConstraint.activate([
                button.widthAnchor.constraint(equalToConstant: 32),
                button.heightAnchor.constraint(equalToConstant: 32)
            ])
        }
        let navigation = NSStackView(views: [sidebarToggle, address, search.searchField, activityToggle])
        navigationExtras = [sidebarToggle, search.searchField, activityToggle]
        navigation.detachesHiddenViews = true
        navigation.spacing = 8
        navigation.alignment = .centerY
        navigation.distribution = .fill
        search.searchField.widthAnchor.constraint(equalToConstant: 180).isActive = true
        search.searchField.setContentCompressionResistancePriority(.required, for: .horizontal)
        address.setContentHuggingPriority(.defaultLow, for: .horizontal)
        address.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let chrome = WindowChromeView(frame: .zero)
        for child in [chrome, headerTabs, navigation, splits.view] {
            child.translatesAutoresizingMaskIntoConstraints = false
            shell.view.addSubview(child)
        }
        NSLayoutConstraint.activate([
            chrome.topAnchor.constraint(equalTo: shell.view.topAnchor),
            chrome.leadingAnchor.constraint(equalTo: shell.view.leadingAnchor),
            chrome.trailingAnchor.constraint(equalTo: shell.view.trailingAnchor),
            chrome.bottomAnchor.constraint(equalTo: splits.view.topAnchor),
            headerTabs.topAnchor.constraint(equalTo: shell.view.topAnchor),
            headerTabs.leadingAnchor.constraint(equalTo: shell.view.leadingAnchor),
            headerTabs.trailingAnchor.constraint(equalTo: shell.view.trailingAnchor),
            headerTabs.heightAnchor.constraint(equalToConstant: 40),
            navigation.topAnchor.constraint(equalTo: headerTabs.bottomAnchor, constant: 4),
            navigation.leadingAnchor.constraint(equalTo: shell.view.leadingAnchor, constant: 12),
            navigation.trailingAnchor.constraint(equalTo: shell.view.trailingAnchor, constant: -12),
            navigation.heightAnchor.constraint(equalToConstant: 36),
            splits.view.topAnchor.constraint(equalTo: navigation.bottomAnchor, constant: 8),
            splits.view.leadingAnchor.constraint(equalTo: shell.view.leadingAnchor),
            splits.view.trailingAnchor.constraint(equalTo: shell.view.trailingAnchor),
            splits.view.bottomAnchor.constraint(equalTo: shell.view.bottomAnchor)
        ])
        window.contentViewController = shell
        window.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(updateChromeAlignment(_:)), name: NSSplitView.didResizeSubviewsNotification, object: splits.splitView)
        window.center()
        address.setNavigationTarget(self, back: #selector(primaryBack(_:)), forward: #selector(primaryForward(_:)), up: #selector(primaryUp(_:)), refresh: #selector(refresh(_:)))
        address.navigate = { [weak self] url in self?.secondaryIsActive = false; self?.navigate(url) }
        address.jumpHistory = { [weak self] snapshot, direction, distance in
            guard let self, self.history == snapshot else { return }
            var proposed = snapshot
            guard proposed.go(direction, distance: distance) else { return }
            self.secondaryIsActive = false
            self.navigate(proposed.location, proposedHistory: proposed)
        }
        address.search = { [weak self] query in
            guard let self, let location = self.history.current else { return }
            self.secondaryIsActive = false
            self.options.query = query
            self.search.searchField.stringValue = query
            self.navigate(location, refresh: true)
        }
        address.invalid = { [weak self] in self?.showError($0) }
        sidebar.navigate = { [weak self] url in
            guard let self else { return }
            if let url {
                if self.companion == nil { self.secondaryIsActive = false }
                self.synchronizeSidebarSelection()
                self.navigateInActivePane(url)
            } else {
                // The folder-only companion keeps its location when Home activates the primary dashboard.
                self.showHome()
            }
        }
        sidebar.openInNewTab = { [weak self] url in self?.openHomeLocation(url, destination: .newTab) }
        sidebar.findTagInFolders = { [weak self] tag in self?.findTagInFolders(tag) }
        sidebar.canReceiveFiles = { [weak self] in self?.fileCommandsAllowed == true }
        sidebar.routeIdentity = { [weak self] in self?.commandIdentity ?? UUID() }
        sidebar.filterTag = { [weak self] tag in
            guard let self, self.commandLocation != nil, self.fileCommandsAllowed else { return }
            self.commandOptions.tag = tag
            if self.secondaryIsActive, let companion = self.companion { companion.tagSelectionActive = true }
            else { self.primaryTagSelectionActive = true }
            self.synchronizeSidebarSelection()
            self.refreshCommandPane()
        }
        browser.open = { [weak self] entry in
            guard let self, self.history.location.scopedTag == nil, !self.isClosed else { return }
            self.secondaryIsActive = false
            self.open(entry)
        }
        browser.home.navigate = { [weak self] url in self?.secondaryIsActive = false; self?.navigate(url) }
        browser.home.openDestination = { [weak self] url, destination in self?.openHomeLocation(url, destination: destination) }
        browser.selectionChanged = { [weak self] selected in
            guard let self, !self.isClosed else { return }
            let wasDelivering = self.isDeliveringPrimarySelection
            self.isDeliveringPrimarySelection = true
            defer { self.isDeliveringPrimarySelection = wasDelivering }
            if self.secondaryIsActive, !self.browser.isDeliveringListingRefresh,
               let responder = self.window?.firstResponder as? NSView, responder.isDescendant(of: self.browser.view) {
                self.secondaryIsActive = false
            }
            if !self.secondaryIsActive, self.history.location.scopedTag == nil {
                self.inspector.update(selected, git: self.gitSnapshot)
                if !self.previewPaneItem.isCollapsed { self.filePreview.updateSelection(selected) }
                self.followQuickLookSelection()
            }
            self.updateStatus(); self.validateCommands()
        }
        browser.sortChanged = { [weak self] field, ascending in
            guard let self, self.history.current != nil, !self.isClosed else { return }
            self.options.sort = field
            self.options.ascending = ascending
            self.refresh(nil)
        }
        browser.sizeChanged = { [weak self] _ in self?.rememberFolderLayout(); self?.application.saveSession() }
        browser.table.rename = { [weak self] in
            guard let self, self.history.location.scopedTag == nil, !self.isClosed else { return }
            self.secondaryIsActive = false
            self.renameItem(nil)
        }
        browser.table.preview = { [weak self] in
            guard let self, self.history.location.scopedTag == nil, !self.isClosed else { return }
            self.secondaryIsActive = false
            self.quickLook(nil)
        }
        browser.collection.rename = browser.table.rename
        browser.collection.preview = browser.table.preview
        browser.receiveDrop = { [weak self] urls, target, modifiers, mask in
            guard let self, !self.isClosed, self.history.location.scopedTag == nil, let destination = target ?? self.history.current else { return false }
            self.secondaryIsActive = false
            return self.application.dropFiles(urls, into: self, folder: destination, modifiers: modifiers, sourceMask: mask)
        }
        browser.springOpen = { [weak self] url in
            guard let self, !self.isClosed, self.history.location.scopedTag == nil else { return }
            self.navigate(url)
        }
        sidebar.receiveDrop = { [weak self] urls, folder, modifiers, mask in
            guard let self, self.fileCommandsAllowed else { return false }
            return self.application.dropFiles(urls, into: self, folder: folder, modifiers: modifiers, sourceMask: mask)
        }
        if let saved {
            options = saved.options
            primaryTagSelectionActive = saved.options.tag != nil
            browser.viewMode = saved.viewMode.flatMap(FileBrowser.ViewMode.init(rawValue:)) ?? (saved.icons ? .icons : .details)
            browser.iconGrouping = saved.iconGrouping.flatMap(FileBrowser.IconGrouping.init(rawValue:)) ?? .none
            browser.groupDirection = saved.groupDirection.flatMap(FileGroupDirection.init(rawValue:)) ?? browser.iconGrouping.legacyDirection
            browser.groupDateUnit = .restoring(saved.groupDateUnit)
        }
        let settings = ExplorerSettingsValues(defaults: layoutDefaults)
        browser.detailsColumnMenu = { [weak self] in self?.detailsColumnMenu() }
        browser.detailsWidthEditContext = { [weak self] in self?.detailsColumnContext() }
        settings.apply(to: self, includeLayout: saved == nil)
        applyPresentationSettings(settings)
        if let size = saved?.iconSize { browser.iconSize = CGFloat(size) }
        previewPaneItem.isCollapsed = !UserDefaults.standard.bool(forKey: "showPreviewPane")
        browser.table.rowHeight = UserDefaults.standard.bool(forKey: "compactRows") ? 23 : 30
        if let scope = saved?.scopedTag { navigate(.scopedTag(scope)) }
        else if let path = saved?.path { pendingLocation = URL(fileURLWithPath: path); navigate(pendingLocation!, refresh: true) }
        else { showHome() }
        if saved?.companionScopedTagRestorationError == nil,
           let destination = saved?.companionScopedTag.map({ NavigationHistory.Location.scopedTag($0) })
            ?? saved?.companionPath.map({ .folder(URL(fileURLWithPath: $0)) })
            ?? (saved?.companionIsHome == true ? NavigationHistory.Location.home : nil) {
            openCompanion(destination, restoring: saved?.companionOptions ?? BrowseOptions())
            if let raw = saved?.companionViewMode, let mode = FileBrowser.ViewMode(rawValue: raw) { companion?.browser.viewMode = mode }
            if let size = saved?.companionIconSize { companion?.browser.iconSize = CGFloat(size) }
            if let raw = saved?.companionIconGrouping { companion?.browser.iconGrouping = FileBrowser.IconGrouping(rawValue: raw) ?? .none }
            if let companion {
                companion.browser.groupDirection = saved?.companionGroupDirection.flatMap(FileGroupDirection.init(rawValue:)) ?? companion.browser.iconGrouping.legacyDirection
                companion.browser.groupDateUnit = .restoring(saved?.companionGroupDateUnit)
            }
        }
        let restorationErrors = [saved?.scopedTagRestorationError, saved?.companionScopedTagRestorationError].compactMap { $0 }
        if !restorationErrors.isEmpty {
            restorationNotice.stringValue = restorationErrors.joined(separator: "\n")
            restorationNoticeHeight.isActive = false
            restorationNotice.isHidden = false
        }
        paneSplit.splitView.isVertical = saved?.paneVertical ?? true
        if let frame = saved?.windowFrame {
            let restored = NSRectFromString(frame)
            if restored.width.isFinite, restored.height.isFinite, restored.origin.x.isFinite, restored.origin.y.isFinite,
               restored.width > 0, restored.height > 0 {
                window.setFrame(FilesWindow.constrainToVisibleScreen(restored, minimum: window.minSize), display: false)
            }
        }
        shell.view.layoutSubtreeIfNeeded()
        updateChromeAlignment()
    }

    required init?(coder: NSCoder) { fatalError("Programmatic window") }

    @objc private func updateChromeAlignment(_ notification: Notification? = nil) {
        (window as? FilesWindow)?.alignWindowButtons(in: headerTabs, rowHeight: 40)
        headerTabs.needsLayout = true
        let collapsed = splits.splitViewItems[0].isCollapsed
        let width = collapsed ? 0 : sidebar.view.frame.width
        if abs(headerTabs.sidebarWidth - width) > 0.5 { headerTabs.sidebarWidth = width }
    }

    private func makeMenu(_ identifier: String) -> NSMenu {
        let menu = NSMenu()
        if identifier == "new" {
            return newItemsMenu()
        } else if identifier == "view" {
            for mode in FileBrowser.ViewMode.allCases {
                let item = menu.addItem(withTitle: mode == .tiles ? "Cards" : mode.rawValue.capitalized, action: #selector(chooseLayout(_:)), keyEquivalent: "")
                item.representedObject = mode.rawValue; item.target = self
            }
            let grouping = NSMenuItem(title: "Group By", action: nil, keyEquivalent: "")
            grouping.submenu = fileGroupingMenu(target: self)
            menu.addItem(grouping)
            menu.addItem(.separator())
            menu.addItem(withTitle: "Dual Pane", action: #selector(toggleDualPane(_:)), keyEquivalent: "").target = self
            for (title, action) in [("Arrange Panes Side by Side", #selector(arrangePanesVertically(_:))), ("Arrange Panes Top and Bottom", #selector(arrangePanesHorizontally(_:))), ("Swap Panes", #selector(swapPanes(_:))), ("Preview Pane", #selector(togglePreviewPane(_:)))] {
                menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
            }
            let sort = NSMenuItem(title: "Sort By", action: nil, keyEquivalent: "")
            sort.submenu = makeMenu("sort")
            menu.addItem(sort)
            menu.addItem(.separator())
            for (title, action) in [("Show Details Pane", #selector(toggleInspector(_:))), ("Show Sidebar", #selector(toggleSidebar(_:))),
                ("Compact Rows", #selector(toggleCompact(_:))), ("Show Hidden Files", #selector(toggleHidden(_:))),
                ("Show File Extensions", #selector(toggleExtensions(_:)))] {
                menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
            }
        } else if identifier == "filter" {
            for (index, kind) in KindFilter.allCases.enumerated() {
                let item = menu.addItem(withTitle: kind.rawValue, action: #selector(changeKind(_:)), keyEquivalent: "")
                item.tag = index; item.target = self
            }
            menu.addItem(.separator())
            let dates = NSMenuItem(title: "Modified", action: nil, keyEquivalent: "")
            dates.submenu = NSMenu(title: "Modified")
            for (title, days) in [("Any Time", 0), ("Last 24 Hours", 1), ("Last 7 Days", 7), ("Last 30 Days", 30)] {
                let item = dates.submenu!.addItem(withTitle: title, action: #selector(changeDateFilter(_:)), keyEquivalent: "")
                item.tag = days; item.target = self
            }
            menu.addItem(dates)
            menu.addItem(withTitle: "Include Subfolders", action: #selector(toggleRecursive(_:)), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Clear Filters", action: #selector(clearFilters(_:)), keyEquivalent: "").target = self
        } else if identifier == "sort" {
            return sortMenu()
        } else {
            let terminal = NSMenuItem(title: "Open in Terminal", action: nil, keyEquivalent: "")
            terminal.image = NSImage(systemSymbolName: "terminal", accessibilityDescription: nil)
            terminal.submenu = terminalMenu()
            menu.addItem(terminal)
            menu.addItem(withTitle: "Share…", action: #selector(shareItems(_:)), keyEquivalent: "").target = self
            menu.addItem(.separator())
            for (title, action) in [("Open With…", #selector(openWith(_:))), ("Quick Look", #selector(quickLook(_:))),
                                ("Rename…", #selector(renameItem(_:))), ("Duplicate", #selector(duplicateItems(_:))),
                ("Tags…", #selector(editTags(_:))),
                ("Show Package Contents", #selector(showPackageContents(_:)))] {
                menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
            }
            menu.addItem(.separator())
            for (title, action) in [("Cut", #selector(cut(_:))), ("Copy", #selector(copy(_:))), ("Paste", #selector(paste(_:))),
                ("Move to Trash…", #selector(trashItems(_:))), ("Copy Path", #selector(copyPath(_:)))] {
                menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
            }
            menu.addItem(.separator())
            for (title, action) in [("Show in Finder", #selector(revealInFinder(_:))),
                ("Pin Current Folder", #selector(pinFolder(_:))), ("Unpin Current Folder", #selector(unpinFolder(_:)))] {
                menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
            }
        }
        return menu
    }

    func sortMenu() -> NSMenu {
        let menu = NSMenu(title: "Sort By")
        for field in SortField.allCases {
            let item = menu.addItem(withTitle: field.title, action: #selector(changeSort(_:)), keyEquivalent: "")
            item.representedObject = field.rawValue
            item.target = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Descending", action: #selector(toggleDescending(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Folders First", action: #selector(toggleFoldersFirst(_:)), keyEquivalent: "").target = self
        return menu
    }

    func openHomeLocation(_ url: URL, destination: HomeLocationDestination) {
        switch destination {
        case .newTab, .newWindow:
            guard let window else { return }
            application.selectWindow(window)
            application.openLocation(url, tab: destination == .newTab)
        case .otherPane:
            leaveCompactOverlay()
            if let companion { companion.navigate(url) }
            else { openCompanion(url) }
        }
    }

    func navigate(_ url: URL, proposedHistory: NavigationHistory? = nil, refresh: Bool = false) {
        guard !isClosed else { return }
        navigationIdentity = UUID()
        address.cancelPendingWork()
        sidebar.cancelPendingNavigation()
        layoutPopover?.close()
        if let scope = history.location.scopedTag { scopedTagSearch.unavailable(scope, reason: "Search stopped because another location was requested.") }
        else { scopedTagSearch.stop() }
        let requestedLayout: FolderLayout?
        if !refresh, history.current != url.standardizedFileURL {
            rememberFolderLayout()
            requestedLayout = folderLayout(for: url)
        } else { requestedLayout = nil }
        let retainedWindowID = window.map { ObjectIdentifier($0) }
        let retainedFolder = history.current
        let retainedListing = acceptedListingGeneration
        let retainedRowsAreCurrent = browser.retainedDetailsTagRowsAreCurrent(listing: retainedListing)
        let token = beginListingRequest(for: url)
        let restoreColumns = history.current?.standardizedFileURL != url.standardizedFileURL || browser.acceptedColumnFolder == nil
        var requestedOptions = options
        if let requestedLayout {
            requestedOptions.sort = requestedLayout.sort
            requestedOptions.ascending = requestedLayout.ascending
        }
        if !refresh {
            requestedOptions.query = ""
            requestedOptions.recursive = false
            requestedOptions.kind = .all
            requestedOptions.modifiedWithinDays = nil
            requestedOptions.tag = nil
        }
        loading = true
        browser.status.stringValue = "Loading \(url.lastPathComponent)…"
        let requested = requestedOptions
        let readDirectory = readDirectory
        listingTask = Task { [weak self] in
            let recoverRetainedActions = { [weak self] in
                guard let self, self.generation == token,
                      self.pendingListingRequest?.token == token else { return }
                self.pendingListingRequest = nil
                self.pendingLocation = nil
                guard !self.isClosed, let retainedWindowID,
                      let currentWindow = self.window, ObjectIdentifier(currentWindow) == retainedWindowID,
                      let retainedFolder, let retainedListing,
                      self.acceptedListingGeneration == retainedListing, retainedListing != token,
                      self.history.location == .folder(retainedFolder), retainedRowsAreCurrent() else { return }
                self.browser.acceptDetailsTagActions()
                self.browser.rebindVisibleDetailsTagActions()
            }
            let finishCancellation = { [weak self] in
                guard let self, self.generation == token, !self.isClosed else { return }
                recoverRetainedActions()
                self.browser.resumeAcceptedCommitPresentation()
                let acceptedRequest = self.acceptedListingGeneration == token
                if acceptedRequest && self.loading { self.cancelledPartialListing = true }
                self.loading = false
                self.pendingLocation = nil
                if let retained = self.history.current {
                    if self.watcher == nil || self.watcherLocation != retained.standardizedFileURL {
                        self.installWatcher(retained)
                    }
                    self.startGitUpdates()
                    self.updateStatus()
                    if !acceptedRequest { self.browser.status.stringValue += " · Navigation cancelled" }
                } else {
                    self.browser.status.stringValue = "Navigation cancelled"
                }
            }
            do {
                try await readDirectory(url, requested) { snapshot in
                    await MainActor.run {
                        guard let self, self.generation == token, !Task.isCancelled else { return }
                        let firstSnapshot = self.acceptedListingGeneration != token
                        self.acceptedListingGeneration = token
                        if firstSnapshot {
                            self.pendingListingRequest = nil
                            self.browser.acceptDetailsTagActions()
                            self.cancelledPartialListing = false
                            self.browser.acceptDetailsSearchContext(requested)
                        }
                        if firstSnapshot, restoreColumns {
                            let settings = ExplorerSettingsValues(defaults: self.layoutDefaults)
                            self.browser.acceptDetailsColumns(folder: url, explicit: settings.detailsColumnOverride(for: url), defaults: settings.defaultDetailsColumns)
                            self.browser.acceptDetailsWidths(settings.detailsColumnWidths(for: url), defaults: settings.defaultDetailsColumnWidths)
                        }
                        if firstSnapshot, self.history.current != url.standardizedFileURL || !refresh {
                            if let proposedHistory { self.history = proposedHistory }
                            else { self.history.visit(url) }
                            self.options = requested
                            self.scopedTagSearch.view.isHidden = true
                            self.browser.resumeFolderSurface()
                            if let requestedLayout {
                                self.browser.viewMode = requestedLayout.viewMode
                                self.browser.iconGrouping = requestedLayout.grouping
                                self.browser.groupDirection = requestedLayout.groupDirection
                                self.browser.groupDateUnit = requestedLayout.groupDateUnit
                                self.browser.iconSize = requestedLayout.iconSize
                            }
                            if !refresh { self.primaryTagSelectionActive = false }
                            self.gitTask?.cancel()
                            self.gitTask = nil
                            self.gitRequestIdentity = UUID()
                            self.gitSnapshot = nil
                            self.address.updateGit(nil)
                            self.browser.updateGit(nil)
                            self.pendingLocation = nil
                            self.application.recordLocation(url)
                            self.search.searchField.stringValue = requested.query
                            self.address.display(.folder(url))
                            if !self.secondaryIsActive { self.synchronizeSidebarSelection() }
                            self.updateLocationTitle()
                            self.application.refreshTabHeaders()
                            self.search.searchField.placeholderString = "Search this folder"
                            self.search.searchField.toolTip = "Search in \(url.path)"
                            self.search.searchField.isEnabled = true
                            self.startGitUpdates()
                        }
                        if self.watcher == nil || self.watcherLocation != url.standardizedFileURL {
                            self.installWatcher(url)
                        }
                        self.skipped = snapshot.skipped
                        self.loading = !snapshot.finished
                        if snapshot.finished { self.applyAdaptiveLayout(to: self.browser, entries: snapshot.entries, folder: url) }
                        let text = snapshot.entries.isEmpty && snapshot.finished ? (requested.query.isEmpty && requested.kind == .all && requested.modifiedWithinDays == nil && requested.tag == nil ? "This folder is empty.\nUse New to create a file or folder." : "No matches in this folder.\nClear or change your search filters.") : ""
                        self.browser.acceptAutomaticDetailsFitListing()
                        self.browser.display(snapshot.entries, message: text, directory: url, listingToken: token, commitSearch: !requested.query.isEmpty || requested.recursive, finished: snapshot.finished, requestedOptions: requested, refresh: refresh)
                        FolderAppearance.apply(to: self.browser, folder: url)
                        if snapshot.finished { self.application.rememberTags(snapshot.entries.flatMap(\.tags)) }
                        if snapshot.finished, !self.selectAfterListing.isEmpty {
                            self.browser.select(urls: self.selectAfterListing)
                            self.selectAfterListing = []
                        }
                        self.address.updateNavigation(self.history)
                        if snapshot.finished { self.refreshGit(nil) }
                        self.updateStatus()
                        self.validateCommands()
                        self.application.saveSession()
                    }
                }
                if Task.isCancelled { finishCancellation() }
            } catch {
                if Task.isCancelled || error is CancellationError {
                    finishCancellation()
                    return
                }
                guard let self, self.generation == token, !self.isClosed, !Task.isCancelled else { return }
                recoverRetainedActions()
                self.browser.resumeAcceptedCommitPresentation()
                self.loading = false
                if let retained = self.history.current,
                   self.watcher == nil || self.watcherLocation != retained.standardizedFileURL {
                    self.installWatcher(retained)
                }
                self.browser.status.stringValue = "Cannot open \(url.path): \(error.localizedDescription)"
                if self.history.location == .home { self.browser.message.stringValue = "Cannot open this location.\nChoose Open Folder to select an accessible folder."; self.browser.message.isHidden = false }
                self.showError(error)
            }
        }
    }

    func showHome(proposedHistory: NavigationHistory? = nil) {
        guard !isClosed else { return }
        cancelledPartialListing = false
        browser.revokeAutomaticDetailsFitListing()
        secondaryIsActive = false
        navigationIdentity = UUID()
        scopedTagSearch.stop()
        scopedTagSearch.view.isHidden = true
        address.cancelPendingWork()
        sidebar.cancelPendingNavigation()
        browser.resumeFolderSurface()
        listingTask?.cancel()
        searchTask?.cancel()
        browser.revokeDetailsTagActions()
        pendingListingRequest = nil
        generation = UUID()
        watcher?.cancel()
        watcher = nil
        watcherGeneration = UUID()
        watcherLocation = nil
        gitTask?.cancel()
        gitTask = nil
        gitRequestIdentity = UUID()
        gitTimer?.invalidate()
        gitSnapshot = nil
        address.updateGit(nil)
        browser.updateGit(nil)
        if let proposedHistory { history = proposedHistory } else { history.visitHome() }
        pendingLocation = nil
        options.query = ""
        loading = false
        updateLocationTitle()
        application.refreshTabHeaders()
        address.display(.home)
        address.updateNavigation(history)
        search.searchField.stringValue = ""
        search.searchField.isEnabled = false
        primaryTagSelectionActive = false
        sidebar.select(nil)
        browser.displayHome(application: application)
        browser.status.stringValue = "Home · \(application.cloudDrives.count) cloud locations · \(application.volumes.count) mounted drives"
        validateCommands()
        application.saveSession()
    }

    func navigate(_ destination: NavigationHistory.Location, proposedHistory: NavigationHistory? = nil, refresh: Bool = false) {
        switch destination {
        case .home: showHome(proposedHistory: proposedHistory)
        case .folder(let url): navigate(url, proposedHistory: proposedHistory, refresh: refresh)
        case .scopedTag(let scope):
            guard !isClosed else { return }
            if history.location.scopedTag == nil { rememberFolderLayout() }
            navigationIdentity = UUID()
            listingTask?.cancel()
            searchTask?.cancel()
            browser.revokeDetailsTagActions()
            pendingListingRequest = nil
            generation = UUID()
            acceptedListingGeneration = nil
            watcherGeneration = UUID()
            watcherLocation = nil
            watcher?.cancel()
            watcher = nil
            installedWatcherCallback = nil
            gitTask?.cancel()
            gitTask = nil
            gitRequestIdentity = UUID()
            gitTimer?.invalidate()
            gitTimer = nil
            gitSnapshot = nil
            selectAfterListing = []
            pendingLocation = nil
            loading = false
            primaryTagSelectionActive = false
            address.cancelPendingWork()
            sidebar.cancelPendingNavigation()
            address.updateGit(nil)
            layoutPopover?.close()
            if let proposedHistory { history = proposedHistory } else { history.visit(destination) }
            browser.suspendFolderSurface()
            if !secondaryIsActive { clearFilePresentation() }
            scopedTagSearch.view.isHidden = false
            search.searchField.stringValue = ""
            search.searchField.isEnabled = false
            address.display(destination)
            address.updateNavigation(history)
            updateLocationTitle()
            synchronizeSidebarSelection()
            scopedTagSearch.start(scope)
            application.refreshTabHeaders()
            validateCommands()
            application.saveSession()
        }
    }

    func clearFilePresentation() {
        inspector.update([])
        filePreview.updateSelection([])
        quickLookURLs = []
        if let panel = quickLookPanelAccess.existing(), panel.currentController as AnyObject? === self {
            panel.orderOut(nil)
        }
    }

    private func synchronizeInspectorSelection() {
        guard !isClosed, fileCommandsAllowed else { inspector.update([]); return }
        inspector.update(commandSelection, git: secondaryIsActive ? nil : gitSnapshot)
    }

    private func updateLocationTitle() {
        let primary = history.location.scopedTag?.title ?? history.current.map { application.locationTitle(for: $0) } ?? "Home"
        window?.title = companion?.route.scopedTag.map { primary + " | " + $0.title } ?? primary
    }

    func findTagInFolders(_ tag: String) {
        guard !tag.isEmpty, !isClosed, let window else { return }
        let pane = secondaryIsActive ? companion : nil
        let initiatedInCompanion = secondaryIsActive
        let identity = pane?.navigationIdentity ?? navigationIdentity
        scopedTagDirectoryPicker(window) { [weak self, weak pane] roots in
            guard let self, !self.isClosed, let roots else { return }
            if initiatedInCompanion {
                guard let pane else { return }
                guard self.companion === pane, pane.navigationIdentity == identity else { return }
            } else {
                guard self.navigationIdentity == identity else { return }
            }
            do {
                let destination = NavigationHistory.Location.scopedTag(try ScopedTagLocation(tag: tag, roots: roots))
                if let pane { pane.navigate(destination) }
                else { self.navigate(destination) }
            } catch { self.showError(error) }
        }
    }

    func locationsChanged() {
        sidebar.favorites = application.favorites
        sidebar.cloudDrives = application.cloudDrives
        sidebar.volumes = application.volumes
        sidebar.ejecting = application.ejecting
        sidebar.reload()
        synchronizeSidebarSelection()
        if history.location == .home {
            browser.displayHome(application: application)
            browser.status.stringValue = "Home · \(application.cloudDrives.count) cloud locations · \(application.volumes.count) mounted drives"
        }
    }

    private func synchronizeSidebarSelection() {
        sidebar.canFilterTag = { [weak self] in self?.commandLocation != nil && self?.fileCommandsAllowed == true }
        if let scope = commandRoute.scopedTag { sidebar.selectTag(scope.tag); return }
        if secondaryIsActive, let companion {
            if companion.tagSelectionActive { sidebar.selectTag(companion.options.tag) }
            else { sidebar.select(companion.location) }
        } else if primaryTagSelectionActive { sidebar.selectTag(options.tag) }
        else { sidebar.select(history.current) }
    }

    func releaseVolume(_ url: URL) {
        companion?.releaseVolume(url)
        let acceptedVolumeAffected = history.current?.isWithin(url) == true
        let interruptedRequest = pendingListingRequest.flatMap { $0.destination.isWithin(url) ? $0 : nil }
        if let scope = history.location.scopedTag {
            navigationIdentity = UUID()
            address.cancelPendingWork()
            // A logical root can reach a mount through an ancestor alias; do not infer unaffected physical scope here.
            let reason = scope.roots.contains(where: { $0.isWithin(url) })
                ? "A selected search folder’s volume is unavailable. Reconnect it before refreshing."
                : "A volume changed. Refresh to revalidate the selected search folders."
            scopedTagSearch.unavailable(scope, reason: reason)
        }
        if acceptedVolumeAffected || pendingLocation?.isWithin(url) == true || interruptedRequest != nil {
            browser.gitCommitDetails.stop()
            browser.revokeAutomaticDetailsFitListing()
            listingTask?.cancel()
            searchTask?.cancel()
            browser.revokeDetailsTagActions()
            if let interruptedRequest, pendingLocation?.standardizedFileURL == interruptedRequest.destination {
                // An unaccepted startup restore must not become a later removal target or saved-path fallback.
                pendingLocation = nil
            }
            pendingListingRequest = nil
            generation = UUID()
            watcher?.cancel()
            watcher = nil
            watcherGeneration = UUID()
            watcherLocation = nil
            gitTask?.cancel()
            gitTimer?.invalidate()
            if interruptedRequest != nil, !acceptedVolumeAffected {
                loading = false
                browser.status.stringValue = "Navigation stopped for volume operation."
                if let retained = history.current {
                    installWatcher(retained)
                    startGitUpdates()
                    browser.resumeAcceptedCommitPresentation()
                }
            }
        }
        if quickLookURLs.contains(where: { $0.isWithin(url) }) {
            if let panel = quickLookPanelAccess.existing(), panel.currentController as AnyObject? === self {
                panel.orderOut(nil)
            }
            quickLookURLs = []
        }
    }

    func volumeRemoved(_ url: URL) {
        if history.location.scopedTag != nil { releaseVolume(url) }
        companion?.volumeRemoved(url)
        if history.current?.isWithin(url) == true || pendingLocation?.isWithin(url) == true || pendingListingRequest?.destination.isWithin(url) == true { showHome() }
    }

    func resumeVolume(_ url: URL) {
        if companion?.location?.isWithin(url) == true { companion?.refresh() }
        if let current = history.current, current.isWithin(url) { installWatcher(current); startGitUpdates(); refresh(nil) }
    }

    private func installWatcher(_ url: URL) {
        watcher?.cancel()
        watcher = nil
        let callback = watcherRefreshCallback(for: url) { [weak self] in self?.refresh(nil) }
        let descriptor = Darwin.open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { watcherLocation = nil; return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename, .revoke], queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { _ = callback() } }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        watcher = source
        installedWatcherCallback = callback
    }

    func watcherRefreshCallback(for url: URL, refresh: @escaping @MainActor () -> Void) -> @MainActor () -> Task<Void, Never> {
        installedWatcherCallback = nil
        watcherGeneration = UUID()
        watcherLocation = url.standardizedFileURL
        let watcherToken = watcherGeneration
        return { [weak self] in
            // Capture the current request when the event arrives, not when its watcher was installed.
            let requestToken = self?.generation
            return Task { @MainActor [weak self] in
                guard let self, self.watcherGeneration == watcherToken, self.generation == requestToken, !self.loading else { return }
                refresh()
            }
        }
    }

    func beginListingRequest(for url: URL) -> UUID {
        browser.gitCommitDetails.beginNavigation()
        browser.revokeAutomaticDetailsFitListing()
        if watcherLocation != url.standardizedFileURL {
            watcherGeneration = UUID()
            watcherLocation = nil
            watcher?.cancel()
            watcher = nil
        }
        listingTask?.cancel()
        browser.revokeDetailsTagActions()
        generation = UUID()
        pendingListingRequest = (generation, url.standardizedFileURL)
        return generation
    }

    func updateStatus() {
        guard history.current != nil else { return }
        let selected = browser.selected
        let size = selected.filter { !$0.isDirectory }.reduce(Int64(0)) { $0 + $1.size }
        browser.status.stringValue = "\(browser.entries.count) \(options.query.isEmpty ? "items" : "matches")" +
            (loading ? " · loading" : "") + (cancelledPartialListing ? " · Listing cancelled · partial results" : "") +
            (selected.isEmpty ? "" : " · \(selected.count) selected · \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))") +
            (options.query.isEmpty ? "" : " · \(options.recursive ? "including subfolders" : "current folder only")") + (options.tag.map { " · Tag: \($0)" } ?? "") + (skipped == 0 ? "" : " · \(skipped) unavailable items")
        browser.table.setAccessibilityLabel("Files in \(history.current!.path)")
    }

    func controlTextDidChange(_ notification: Notification) {
        guard history.current != nil, !isClosed else { return }
        options.query = search.searchField.stringValue
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(180)); self?.refresh(nil) }
            catch is CancellationError { return }
            catch { self?.showError(error) }
        }
    }

    @objc func editAddress(_ sender: Any?) { if secondaryIsActive { companion?.editAddress() } else { address.edit(sender) } }
    @objc func showCommandPalette(_ sender: Any?) {
        guard let window, window.attachedSheet == nil else { return }
        commandPalette = CommandPalette(host: window) { [weak self] text in
            do { self?.navigateInActivePane(try NavigationHistory.parse(text)) } catch { self?.showError(error) }
        }
    }
    @objc func customizeToolbar(_ sender: Any?) { commandBar.showCustomizationMenu(relativeTo: commandBar) }
    func applyPresentationSettings(_ values: ExplorerSettingsValues, changedKey key: String? = nil) {
        if key == DateTimeFormat.preferenceKey {
            let format = DateTimeFormat(defaults: values.defaults)
            inspector.setDateTimeFormat(format)
            filePreview.setDateTimeFormat(format)
            for controller in propertiesWindows.values where controller.window?.isVisible == true {
                controller.properties.setDateTimeFormat(format)
            }
        }
        if key == nil || key == "explorerIconSize" {
            browser.iconSize = values.iconSize
            companion?.browser.iconSize = values.iconSize
        }
        if key == nil || key == "explorerTextSize" || key == "compactRows" {
            companion?.browser.table.rowHeight = browser.table.rowHeight
            if key != nil {
                for pane in [browser, companion?.browser].compactMap({ $0 }) where pane.viewMode == .list {
                    if let layout = pane.collection.collectionViewLayout as? NSCollectionViewFlowLayout {
                        layout.itemSize.height = pane.table.rowHeight
                        layout.invalidateLayout()
                    }
                }
            }
        }
        if key == nil || key == "showPreviewPane", values.defaults.object(forKey: "showPreviewPane") != nil {
            previewPaneItem.isCollapsed = !values.defaults.bool(forKey: "showPreviewPane")
            if key != nil {
                if previewPaneItem.isCollapsed { filePreview.clearPreview() }
                else { filePreview.updateSelection(commandSelection) }
            }
        }
        if key == nil || key == "explorerTextSize" {
            values.applyTextSize(in: browser.view)
            if let companion { values.applyTextSize(in: companion.view) }
        }
    }
    func applyAdaptiveLayout(to browser: FileBrowser, entries: [FileEntry], folder: URL) {
        guard adaptiveLayoutEnabled(folder), !entries.isEmpty else { return }
        do {
            let raw = try FilesNativeCore.adaptiveLayout(entries.map(\.url))
            if let mode = FileBrowser.ViewMode(rawValue: raw) { browser.viewMode = mode }
        } catch { browser.status.stringValue = error.localizedDescription }
    }
    private func adaptiveLayoutEnabled(_ folder: URL?) -> Bool {
        let defaults = UserDefaults.standard
        return folder.flatMap { defaults.dictionary(forKey: "adaptiveFolderLayouts")?[$0.standardizedFileURL.path] as? Bool } ?? defaults.bool(forKey: "adaptiveLayout")
    }
    private func setAdaptiveLayout(_ enabled: Bool, folder: URL?) {
        guard let folder else { return }
        var values = UserDefaults.standard.dictionary(forKey: "adaptiveFolderLayouts") ?? [:]
        values[folder.standardizedFileURL.path] = enabled
        UserDefaults.standard.set(values, forKey: "adaptiveFolderLayouts")
    }

    private func canActivateDetailsTag(folder: URL, listing: UUID) -> Bool {
        !isClosed && pendingListingRequest == nil && browser.detailsTagActionEpoch != nil &&
            acceptedListingGeneration == listing &&
            history.location == .folder(folder) && browser.acceptedColumnFolder == folder &&
            !browser.isSuspended && !browser.showingHome && !browser.acceptedSearchResults
    }

    func detailsColumnContext(for pane: CompanionPane? = nil) -> DetailsWidthEditContext? {
        let primary = pane == nil
        let owner = pane?.browser ?? browser
        let location = pane?.location ?? (primary ? history.current : nil)
        guard !isClosed, let folder = location?.standardizedFileURL,
              owner.acceptedColumnFolder == folder, !owner.showingHome, !owner.isSuspended,
              primary || (companion === pane && pane?.canEditDetailsColumns == true) else { return nil }
        let identity = pane?.navigationIdentity ?? navigationIdentity
        let mode = owner.viewMode
        let searchResults = owner.acceptedSearchResults
        let modeIdentity = owner.detailsModeIdentity
        let isCurrent = { [weak self, weak pane, weak owner] in
            guard let self, let owner, !self.isClosed,
                  owner.acceptedColumnFolder == folder, !owner.showingHome, !owner.isSuspended,
                  owner.viewMode == mode, owner.detailsModeIdentity == modeIdentity,
                  owner.acceptedSearchResults == searchResults else { return false }
            if primary {
                return self.browser === owner && self.navigationIdentity == identity && self.history.current?.standardizedFileURL == folder
            }
            guard let pane, self.companion === pane, pane.canEditDetailsColumns else { return false }
            return pane.browser === owner && pane.navigationIdentity == identity && pane.location?.standardizedFileURL == folder
        }
        return DetailsWidthEditContext(isCurrent: isCurrent, save: { [weak self] edits in
            guard let self, isCurrent() else { return }
            ExplorerSettingsValues(defaults: self.layoutDefaults).saveDetailsColumnWidths(edits, folder: folder)
        })
    }

    func detailsColumnMenu(for pane: CompanionPane? = nil) -> NSMenu? {
        let owner = pane?.browser ?? browser
        guard let context = detailsColumnContext(for: pane), let folder = owner.acceptedColumnFolder else { return nil }
        let visibility = owner.desiredDetailsColumns
        let widths = owner.desiredDetailsWidths
        return owner.makeDetailsColumnMenu(isCurrent: context.isCurrent, change: { [weak self, weak owner] id, visible in
            guard let self, let owner, context.isCurrent(),
                  (id != .git || owner.gitStatusColumnAvailable),
                  !id.isCommit || owner.commitColumnsAvailable else { return }
            owner.editDetailsColumn(id, visible: visible)
            ExplorerSettingsValues(defaults: self.layoutDefaults).saveDetailsColumns(owner.desiredDetailsColumns, folder: folder)
        }, setDefault: { [weak self, weak owner] in
            guard let self, let owner, context.isCurrent() else { return }
            let values = ExplorerSettingsValues(defaults: self.layoutDefaults)
            let changedKeys = values.promoteDetailsDefaults(visibility: visibility, widths: widths,
                pathAvailable: owner.pathColumnAvailable, commitAvailable: owner.commitColumnsAvailable,
                gitStatusAvailable: owner.gitStatusColumnAvailable)
            for key in changedKeys { self.application.applySettings(values, changedKey: key) }
        })
    }

    func rememberFolderLayout() {
        let values = ExplorerSettingsValues(defaults: layoutDefaults)
        values.saveLayout(from: self)
        guard values.rememberFolderLayout else { return }
        var layouts = layoutDefaults.dictionary(forKey: "folderLayouts") ?? [:]
        if let path = history.current?.standardizedFileURL.path, var value = layouts[path] as? [String: Any] { value["size"] = Double(browser.iconSize); layouts[path] = value }
        if let companion, let path = companion.location?.standardizedFileURL.path {
            var saved = layouts[path] as? [String: Any] ?? [:]
            saved.merge(["view": companion.browser.viewMode.rawValue, "group": companion.browser.iconGrouping.rawValue, "groupDirection": companion.browser.groupDirection.rawValue, "groupDateUnit": companion.browser.groupDateUnit.rawValue, "sort": companion.options.sort.rawValue, "ascending": companion.options.ascending, "size": Double(companion.browser.iconSize)]) { _, current in current }
            layouts[path] = saved
        }
        layoutDefaults.set(layouts, forKey: "folderLayouts")
    }
    private struct FolderLayout {
        let viewMode: FileBrowser.ViewMode
        let grouping: FileBrowser.IconGrouping
        let groupDirection: FileGroupDirection
        let groupDateUnit: FileGroupDateUnit
        let iconSize: CGFloat
        let sort: SortField
        let ascending: Bool
    }
    private func folderLayout(for url: URL) -> FolderLayout {
        let defaults = layoutDefaults
        let values = ExplorerSettingsValues(defaults: defaults)
        let saved = values.rememberFolderLayout ? defaults.dictionary(forKey: "folderLayouts")?[url.standardizedFileURL.path] as? [String: Any] : nil
        return FolderLayout(
            viewMode: FileBrowser.ViewMode(rawValue: saved?["view"] as? String ?? defaults.string(forKey: "defaultViewMode") ?? browser.viewMode.rawValue) ?? .details,
            grouping: values.grouping(for: url, fallback: browser.iconGrouping),
            groupDirection: values.groupDirection(for: url, fallback: browser.groupDirection),
            groupDateUnit: values.groupDateUnit(for: url),
            iconSize: (saved?["size"] as? Double).map { CGFloat($0) } ?? browser.iconSize,
            sort: SortField(rawValue: saved?["sort"] as? String ?? defaults.string(forKey: "defaultSortField") ?? options.sort.rawValue) ?? .name,
            ascending: saved?["ascending"] as? Bool ?? defaults.object(forKey: "defaultSortAscending") as? Bool ?? options.ascending)
    }
    @objc func chooseLayout(_ sender: NSMenuItem) {
        guard fileCommandsAllowed else { return }
        guard let raw = sender.representedObject as? String, let mode = FileBrowser.ViewMode(rawValue: raw) else { return }
        commandBrowser.viewMode = mode
        setAdaptiveLayout(false, folder: commandLocation)
        FolderAppearance.apply(to: commandBrowser, folder: commandLocation)
        validateCommands(); rememberFolderLayout(); application.saveSession()
    }
    @objc func togglePreviewPane(_ sender: Any?) {
        leaveCompactOverlay()
        previewPaneItem.isCollapsed.toggle()
        if previewPaneItem.isCollapsed { filePreview.clearPreview() }
        else { filePreview.updateSelection(commandSelection) }
        UserDefaults.standard.set(!previewPaneItem.isCollapsed, forKey: "showPreviewPane")
        validateCommands()
    }
    @objc func showProperties(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        prepareProperties(Array(commandSelection.prefix(10).map(\.url)))
    }
    private func prepareProperties(_ urls: [URL]) {
        guard let origin = captureTagEditOrigin() else {
            cancelTagPreparation()
            for url in urls { presentProperties(url) }
            return
        }
        prepareTags(origin: origin, stale: { [weak self] in
            for url in urls {
                self?.presentProperties(url, tagError: "Selection changed while tags were being prepared. Reopen Properties to edit tags.")
            }
        }) { [weak self] result in
            guard let self else { return }
            for url in urls {
                switch result {
                case .success(let session):
                    let single = TagEditSession(scope: session.scope, snapshots: session.snapshots.filter { $0.logicalURL == url })
                    self.presentProperties(url, session: single, origin: origin)
                case .failure(let error): self.presentProperties(url, origin: origin, tagError: tagEditFailureMessage(error))
                }
            }
        }
    }
    private func presentProperties(_ url: URL, session: TagEditSession? = nil,
                                   origin: TagEditOrigin? = nil, tagError: String? = nil) {
        guard !isClosed, origin?.isCurrent() != false else { return }
        let controller: FilePropertiesWindowController
        if let existing = propertiesWindows[url], existing.window?.isVisible == true {
            controller = existing
        } else {
            controller = FilePropertiesWindowController(url: url, dateTimeFormat: DateTimeFormat(defaults: layoutDefaults),
                tagSession: session, tagIsCurrent: { origin?.isCurrent() == true }, tagSubmit: { [weak self] session, changes, completion in
                    guard let self, let origin, origin.isCurrent() else { return false }
                    return self.application.applyTagEdit(session, changes: changes) { [weak self] message in
                        completion(message)
                        self?.deliverTagOutcome(message, origin: origin)
                    }
                }, tagError: tagError)
        }
        propertiesWindows[url] = controller
        controller.showWindow(nil); controller.window?.makeKeyAndOrderFront(nil)
    }
    func makeLayoutPicker() -> LayoutPicker {
        let identity = commandIdentity
        let choices = FilesUI.layoutChoices
        let picker = LayoutPicker(choices: choices, selected: commandBrowser.viewMode.rawValue, size: Double(commandBrowser.iconSize), hidden: secondaryIsActive ? companion?.options.showHidden ?? false : options.showHidden, extensions: !UserDefaults.standard.bool(forKey: "hideExtensions"), adaptive: adaptiveLayoutEnabled(commandLocation), grouping: commandBrowser.iconGrouping, groupDirection: commandBrowser.groupDirection, dateUnit: commandBrowser.groupDateUnit)
        picker.group = { [weak self, weak picker] grouping in
            guard let self, self.isCurrentCommand(identity) else { return }
            self.groupFiles(by: grouping)
            picker?.displaySelectedLayout(self.commandBrowser.viewMode.rawValue)
        }
        picker.groupDirectionChanged = { [weak self] direction in if let self, self.isCurrentCommand(identity) { self.setGroupDirection(direction) } }
        picker.groupDateUnitChanged = { [weak self] unit in if let self, self.isCurrentCommand(identity) { self.setGroupDateUnit(unit) } }
        picker.choose = { [weak self] raw in
            guard let self, self.isCurrentCommand(identity), let mode = FileBrowser.ViewMode(rawValue: raw) else { return }
            self.setAdaptiveLayout(false, folder: self.commandLocation)
            self.commandBrowser.viewMode = mode; FolderAppearance.apply(to: self.commandBrowser, folder: self.commandLocation); self.validateCommands(); self.rememberFolderLayout(); self.application.saveSession()
        }
        picker.resize = { [weak self] size in
            guard let self, self.isCurrentCommand(identity) else { return }
            self.commandBrowser.iconSize = CGFloat(size); self.rememberFolderLayout(); self.application.saveSession()
        }
        picker.toggleHidden = { [weak self] in if let self, self.isCurrentCommand(identity) { self.toggleHidden(nil) } }
        picker.toggleExtensions = { [weak self] in if let self, self.isCurrentCommand(identity) { self.toggleExtensions(nil) } }
        picker.toggleAdaptive = { [weak self] in
            guard let self, self.isCurrentCommand(identity) else { return }
            self.setAdaptiveLayout(!self.adaptiveLayoutEnabled(self.commandLocation), folder: self.commandLocation)
            self.refreshCommandPane()
        }
        return picker
    }
    @objc func showLayoutPicker(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        let popover = NSPopover(); popover.behavior = .transient; popover.contentViewController = makeLayoutPicker()
        let anchor = (sender as? NSView) ?? (sender as? NSToolbarItem)?.view ?? address
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
        layoutPopover = popover
    }
    @objc func focusSearch(_ sender: Any?) { leaveCompactOverlay(); if secondaryIsActive { companion?.focusSearch() } else if history.current != nil { window?.makeFirstResponder(search.searchField) } }
    @objc func refresh(_ sender: Any?) { navigate(history.location, refresh: true) }
    @objc func refreshActivePane(_ sender: Any?) {
        if secondaryIsActive { companion?.refresh() }
        else { refresh(sender) }
    }
    @objc func toggleDualPane(_ sender: Any?) {
        leaveCompactOverlay()
        if let companion {
            companion.closePane()
            if let item = paneSplit.splitViewItems.last { paneSplit.removeSplitViewItem(item) }
            self.companion = nil
            secondaryIsActive = false
            updateLocationTitle()
            application.refreshTabHeaders()
            window?.minSize = NSSize(width: 900, height: 600)
        } else {
            switch history.location {
            case .home: openCompanion(FileManager.default.homeDirectoryForCurrentUser)
            case .folder, .scopedTag: openCompanion(history.location)
            }
        }
        application.saveSession()
    }
    private func capturePreviewTagActivation(for entry: FileEntry) -> ((FileTag) -> Void)? {
        let browser = commandBrowser
        guard !isClosed, !previewPaneItem.isCollapsed, commandSelection == [entry],
              let window, filePreview.view.window === window,
              !filePreview.view.isHiddenOrHasHiddenAncestor,
              let activate = browser.captureSelectedTagActivation(for: entry) else { return nil }
        return { [weak self, weak browser, weak window] tag in
            guard let self, let browser, let window, !self.isClosed,
                  self.window === window, self.filePreview.view.window === window,
                  !self.previewPaneItem.isCollapsed, !self.filePreview.view.isHiddenOrHasHiddenAncestor,
                  self.commandBrowser === browser, self.commandSelection == [entry] else { return }
            activate(tag)
        }
    }

    private func capturePreviewTagEdit(for entry: FileEntry) -> (() -> Void)? {
        let browser = commandBrowser
        guard !isClosed, !previewPaneItem.isCollapsed, commandSelection == [entry],
              let window, filePreview.view.window === window, browser.view.window === window,
              !filePreview.view.isHiddenOrHasHiddenAncestor,
              let origin = captureTagEditOrigin(), origin.targetURLs == [entry.url] else { return nil }
        return { [weak self, weak browser, weak window] in
            guard let self, let browser, let window, !self.isClosed,
                  self.window === window, self.filePreview.view.window === window,
                  browser.view.window === window, self.commandBrowser === browser,
                  !self.previewPaneItem.isCollapsed, !self.filePreview.view.isHiddenOrHasHiddenAncestor,
                  self.commandSelection == [entry], origin.isCurrent() else { return }
            // Preview admission ends here; preparation and the sheet retain the original pane.
            self.editTags(origin: origin)
        }
    }

    func openCompanion(_ location: URL, restoring savedOptions: BrowseOptions? = nil) {
        openCompanion(.folder(location), restoring: savedOptions)
    }

    func openCompanion(_ destination: NavigationHistory.Location, restoring savedOptions: BrowseOptions? = nil,
                       readDirectory: DirectoryReadOperation? = nil) {
        leaveCompactOverlay()
        if let companion {
            companion.closePane()
            if let item = paneSplit.splitViewItems.last { paneSplit.removeSplitViewItem(item) }
        }
        let pane = CompanionPane(queryFactory: scopedTagQueryFactory, standardLocations: standardLocations, finderDispatch: finderDispatch, commitFactory: commitFactory)
        pane.gitReader = gitReader
        pane.gitFolderExcluded = { [weak self, weak pane] folder in
            guard let self, self.companion === pane, !self.isClosed else { return true }
            return self.application.ejecting.contains { folder.isWithin($0) }
        }
        if let readDirectory { pane.readDirectory = readDirectory }
        pane.columnSettings = { [weak self] in ExplorerSettingsValues(defaults: self?.layoutDefaults ?? .standard) }
        pane.browser.updateInheritedDetailsColumns(ExplorerSettingsValues(defaults: layoutDefaults).defaultDetailsColumns)
        pane.browser.detailsColumnMenu = { [weak self, weak pane] in
            guard let pane else { return nil }
            return self?.detailsColumnMenu(for: pane)
        }
        pane.browser.detailsWidthEditContext = { [weak self, weak pane] in
            guard let pane else { return nil }
            return self?.detailsColumnContext(for: pane)
        }
        pane.browser.setAutomaticallyFitsDetailsColumns(ExplorerSettingsValues(defaults: layoutDefaults).automaticallyFitsDetailsColumns)
        pane.browser.setDateTimeFormat(DateTimeFormat(defaults: layoutDefaults))
        if let savedOptions {
            pane.options = savedOptions
            pane.tagSelectionActive = savedOptions.tag != nil
        }
        if let location = destination.url {
            pane.browser.iconGrouping = ExplorerSettingsValues(defaults: layoutDefaults).grouping(for: location)
            pane.browser.groupDirection = ExplorerSettingsValues(defaults: layoutDefaults).groupDirection(for: location)
            pane.browser.groupDateUnit = ExplorerSettingsValues(defaults: layoutDefaults).groupDateUnit(for: location)
        }
        var groupingFolder = destination.url?.standardizedFileURL
        pane.primarySelection = { [weak self] in
            guard let self, self.history.location.scopedTag == nil, !self.isClosed else { return [] }
            return self.browser.selected.map(\.url)
        }
        pane.primaryLocation = { [weak self] in self?.history.current }
        pane.transfer = { [weak self] urls, destination, mode in self?.transfer(urls, to: destination, mode: mode) }
        pane.reportError = { [weak self] error in self?.showError(error) }
        pane.changed = { [weak self, weak pane] in
            guard let self, self.companion === pane else { return }
            self.sidebar.cancelPendingNavigation()
            if self.secondaryIsActive, pane?.route.scopedTag != nil { self.clearFilePresentation() }
            self.updateLocationTitle()
            self.application.refreshTabHeaders()
            if self.secondaryIsActive {
                self.synchronizeSidebarSelection()
                self.validateCommands()
            }
            self.application.saveSession()
        }
        pane.activate = { [weak self, weak pane] in
            guard let self, self.companion === pane, !self.isClosed else { return }
            self.secondaryIsActive = true
            self.validateCommands()
        }
        pane.scopedTagSearch.isCurrentPane = { [weak self, weak pane] in self?.secondaryIsActive == true && self?.companion === pane && self?.isClosed == false }
        pane.isDetailsTagOwnerCurrent = { [weak self, weak pane] in
            guard let self, let pane else { return false }
            return !self.isClosed && self.companion === pane
        }
        pane.browser.tagActivationChanged = { [weak self, weak pane] in
            guard let self, let pane, self.companion === pane,
                  self.commandBrowser === pane.browser else { return }
            self.filePreview.refreshTagActivation()
        }
        pane.browser.captureDetailsTagRemoval = { [weak self, weak pane] folder, listing in
            guard let self, let pane, self.companion === pane else { return nil }
            return self.captureDetailsTagRemoval(folder: folder, listing: listing, pane: pane)
        }
        pane.browser.sizeChanged = { [weak self] _ in self?.rememberFolderLayout(); self?.application.saveSession() }
        pane.selectionChanged = { [weak self, weak pane] entries in
            guard let self, self.companion === pane, !self.isClosed, self.secondaryIsActive else { return }
            guard self.fileCommandsAllowed else { self.clearFilePresentation(); return }
            self.synchronizeSidebarSelection()
            self.inspector.update(entries); self.validateCommands()
            if !self.previewPaneItem.isCollapsed { self.filePreview.updateSelection(entries) }
            self.followQuickLookSelection()
        }
        pane.openFile = { [weak self] in self?.open($0) }
        pane.preview = { [weak self] in self?.quickLook(nil) }
        pane.rename = { [weak self] in self?.renameItem(nil) }
        pane.restoreGrouping = { [weak self, weak pane] url in
            guard let self, let pane else { return }
            if groupingFolder != url.standardizedFileURL {
                pane.browser.iconGrouping = ExplorerSettingsValues(defaults: self.layoutDefaults).grouping(for: url, fallback: pane.browser.iconGrouping)
                pane.browser.groupDirection = ExplorerSettingsValues(defaults: self.layoutDefaults).groupDirection(for: url, fallback: pane.browser.groupDirection)
                pane.browser.groupDateUnit = ExplorerSettingsValues(defaults: self.layoutDefaults).groupDateUnit(for: url)
                groupingFolder = url.standardizedFileURL
            }
        }
        pane.adaptLayout = { [weak self, weak pane] entries, url in
            guard let self, let pane else { return }
            self.applyAdaptiveLayout(to: pane.browser, entries: entries, folder: url)
        }
        pane.receiveDrop = { [weak self, weak pane] urls, destination, flags, mask in
            guard let self, let pane, self.companion === pane, pane.route.scopedTag == nil, !self.isClosed else { return false }
            return self.application.dropFiles(urls, into: self, folder: destination, modifiers: flags, sourceMask: mask)
        }
        let item = NSSplitViewItem(viewController: pane)
        item.minimumThickness = 440
        paneSplit.addSplitViewItem(item)
        companion = pane
        window?.minSize = NSSize(width: 1100, height: 600)
        if let window, window.frame.width < 1200 { var frame = window.frame; frame.size.width = 1200; window.setFrame(frame, display: true) }
        pane.navigate(destination, refresh: savedOptions != nil)
    }
    @objc private func primaryBack(_ sender: Any?) { secondaryIsActive = false; goBack(sender) }
    @objc private func primaryForward(_ sender: Any?) { secondaryIsActive = false; goForward(sender) }
    @objc private func primaryUp(_ sender: Any?) { secondaryIsActive = false; goUp(sender) }
    @objc func goBack(_ sender: Any?) {
        if secondaryIsActive { companion?.goBack(); return }
        guard history.canGoBack else { return }
        var next = history; next.goBack()
        navigate(next.location, proposedHistory: next)
    }
    @objc func goForward(_ sender: Any?) {
        if secondaryIsActive { companion?.goForward(); return }
        guard history.canGoForward else { return }
        var next = history; next.goForward()
        navigate(next.location, proposedHistory: next)
    }
    @objc func goUp(_ sender: Any?) { if let current = commandLocation, current.path != "/" { navigateInActivePane(current.deletingLastPathComponent()) } }
    @objc func goHome(_ sender: Any?) { showHome() }
    @objc func toggleInspector(_ sender: Any?) {
        leaveCompactOverlay()
        inspectorItem.isCollapsed.toggle()
        if !inspectorItem.isCollapsed { synchronizeInspectorSelection() }
        inspector.synchronizeDateClock()
        validateCommands()
    }
    @objc func toggleSidebar(_ sender: Any?) { leaveCompactOverlay(); splits.splitViewItems[0].isCollapsed.toggle(); updateChromeAlignment() }

    @objc func toggleCompactOverlay(_ sender: Any?) {
        let enabled = !isCompactOverlay
        for controller in application.controllers where controller.group == group { controller.setCompactOverlay(enabled) }
        application.saveSession()
    }

    private func leaveCompactOverlay() {
        if isCompactOverlay { toggleCompactOverlay(nil) }
    }

    func setCompactOverlay(_ enabled: Bool) {
        guard let window = window as? FilesWindow, enabled != window.isCompactOverlay else { return }
        guard !window.styleMask.contains(.fullScreen) else { return }
        if enabled {
            let secondary = companion == nil ? nil : paneSplit.splitViewItems.last
            compactPresentation = (splits.splitViewItems.map(\.isCollapsed), secondary?.isCollapsed, secondary?.canCollapse, secondaryIsActive)
            secondaryIsActive = false
            for (index, item) in splits.splitViewItems.enumerated() where index != 1 { item.isCollapsed = true }
            if let secondary { secondary.canCollapse = true; secondary.isCollapsed = true }
            navigationExtras.forEach { $0.isHidden = true }
            commandBar.isHidden = true
            commandBarHeight.constant = 0
            guard window.setCompactOverlay(true) else {
                restoreCompactPresentation()
                return
            }
        } else {
            guard window.setCompactOverlay(false) else { return }
            restoreCompactPresentation()
        }
        headerTabs.allowsTabDragging = !enabled
        window.contentView?.layoutSubtreeIfNeeded()
        updateChromeAlignment()
        validateCommands()
    }

    private func restoreCompactPresentation() {
        if let state = compactPresentation {
            for (item, collapsed) in zip(splits.splitViewItems, state.collapsed) { item.isCollapsed = collapsed }
            if companion != nil, let collapsed = state.companionCollapsed, let item = paneSplit.splitViewItems.last {
                item.isCollapsed = collapsed
                item.canCollapse = state.companionCanCollapse ?? false
            }
            secondaryIsActive = state.secondaryActive && companion != nil
        }
        compactPresentation = nil
        navigationExtras.forEach { $0.isHidden = false }
        commandBar.isHidden = false
        commandBarHeight.constant = 40
    }
    @objc func showDetails(_ sender: Any?) { guard fileCommandsAllowed else { return }; commandBrowser.viewMode = .details; validateCommands(); rememberFolderLayout(); application.saveSession() }
    @objc func showIcons(_ sender: Any?) { guard fileCommandsAllowed else { return }; commandBrowser.viewMode = .icons; validateCommands(); rememberFolderLayout(); application.saveSession() }
    @objc func showGallery(_ sender: Any?) { guard fileCommandsAllowed else { return }; commandBrowser.viewMode = .gallery; validateCommands(); rememberFolderLayout(); application.saveSession() }
    @objc func changeIconGrouping(_ sender: NSMenuItem) {
        guard fileCommandsAllowed else { return }
        let grouping: FileBrowser.IconGrouping
        if let raw = sender.representedObject as? String {
            guard let value = FileBrowser.IconGrouping(rawValue: raw) else { return }
            grouping = value
        } else {
            guard FileBrowser.IconGrouping.allCases.indices.contains(sender.tag) else { return }
            grouping = FileBrowser.IconGrouping.allCases[sender.tag]
        }
        groupFiles(by: grouping)
    }
    @objc func changeDateGrouping(_ sender: NSMenuItem) {
        guard fileCommandsAllowed else { return }
        guard let selection = sender.representedObject as? [String: String],
              let raw = selection["group"], let grouping = FileGrouping(rawValue: raw), grouping.isDate,
              let rawUnit = selection["unit"], let unit = FileGroupDateUnit(rawValue: rawUnit) else { return }
        commandBrowser.groupDateUnit = unit
        groupFiles(by: grouping)
    }
    @objc func changeGroupDirection(_ sender: NSMenuItem) {
        guard fileCommandsAllowed else { return }
        guard let raw = sender.representedObject as? String, let direction = FileGroupDirection(rawValue: raw) else { return }
        setGroupDirection(direction)
    }
    private func setGroupDirection(_ direction: FileGroupDirection) {
        guard fileCommandsAllowed, commandLocation != nil else { return }
        guard commandBrowser.iconGrouping != .none else { return }
        commandBrowser.groupDirection = direction
        validateCommands(); application.saveSession()
        ExplorerSettingsValues(defaults: layoutDefaults).saveGrouping(from: commandBrowser, folder: commandLocation)
    }
    private func groupFiles(by grouping: FileBrowser.IconGrouping) {
        guard fileCommandsAllowed, commandLocation != nil else { return }
        commandBrowser.iconGrouping = grouping
        if ![.icons, .list, .tiles].contains(commandBrowser.viewMode) { commandBrowser.viewMode = .icons }
        validateCommands(); application.saveSession()
        ExplorerSettingsValues(defaults: layoutDefaults).saveGrouping(from: commandBrowser, folder: commandLocation)
    }
    private func setGroupDateUnit(_ unit: FileGroupDateUnit) {
        guard fileCommandsAllowed, commandLocation != nil else { return }
        guard commandBrowser.iconGrouping.isDate else { return }
        commandBrowser.groupDateUnit = unit
        validateCommands(); application.saveSession()
        ExplorerSettingsValues(defaults: layoutDefaults).saveGrouping(from: commandBrowser, folder: commandLocation)
    }
    @objc func connectToServer(_ sender: Any?) { HomeLocations.connect(from: window) }
    func refreshCommandPane() { if secondaryIsActive { companion?.refresh() } else { refresh(nil) } }
    @objc func selectAllItems(_ sender: Any?) { guard fileCommandsAllowed else { return }; commandBrowser.select(urls: commandBrowser.entries.map(\.url)) }
    @objc func invertSelection(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        let selected = Set(commandSelection.map(\.url))
        commandBrowser.select(urls: commandBrowser.entries.map(\.url).filter { !selected.contains($0) })
    }
    @objc func clearSelection(_ sender: Any?) { guard fileCommandsAllowed else { return }; commandBrowser.select(urls: []) }
    @objc func clearFilters(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        commandOptions.kind = .all
        commandOptions.modifiedWithinDays = nil
        commandOptions.tag = nil
        commandOptions.recursive = false
        if secondaryIsActive, let companion { companion.tagSelectionActive = true }
        else { primaryTagSelectionActive = true }
        synchronizeSidebarSelection()
        refreshCommandPane()
    }
    @objc func toggleHidden(_ sender: Any?) { guard fileCommandsAllowed else { return }; commandOptions.showHidden.toggle(); UserDefaults.standard.set(commandOptions.showHidden, forKey: "showHiddenFiles"); refreshCommandPane() }
    @objc func toggleFoldersFirst(_ sender: Any?) { guard fileCommandsAllowed else { return }; commandOptions.foldersFirst.toggle(); refreshCommandPane() }
    @objc func toggleDescending(_ sender: Any?) { guard fileCommandsAllowed else { return }; commandOptions.ascending.toggle(); refreshCommandPane() }
    @objc func toggleCompact(_ sender: Any?) { guard fileCommandsAllowed else { return }; let compact = browser.table.rowHeight != 23; browser.table.rowHeight = compact ? 23 : 30; UserDefaults.standard.set(compact, forKey: "compactRows") }
    @objc func toggleExtensions(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: "hideExtensions"), forKey: "hideExtensions")
        for controller in application.controllers { controller.browser.refreshLabels(application: application); controller.companion?.browser.refreshLabels(application: application) }
    }
    @objc func changeSort(_ sender: NSMenuItem) {
        guard fileCommandsAllowed else { return }
        guard let raw = sender.representedObject as? String, let field = SortField(rawValue: raw) else { return }
        commandOptions.sort = field
        rememberFolderLayout()
        refreshCommandPane()
    }
    @objc func toggleRecursive(_ sender: Any?) { guard fileCommandsAllowed else { return }; commandOptions.recursive.toggle(); refreshCommandPane() }
    @objc func changeKind(_ sender: NSMenuItem) { guard fileCommandsAllowed else { return }; commandOptions.kind = KindFilter.allCases[sender.tag]; refreshCommandPane() }
    @objc func changeDateFilter(_ sender: NSMenuItem) { guard fileCommandsAllowed else { return }; commandOptions.modifiedWithinDays = sender.tag == 0 ? nil : sender.tag; refreshCommandPane() }
    @objc func pinFolder(_ sender: Any?) { if let current = commandLocation { application.pin(current) } }
    @objc func unpinFolder(_ sender: Any?) { if let current = commandLocation { application.unpin(current) } }
    @objc func showPackageContents(_ sender: Any?) { guard fileCommandsAllowed else { return }; if let entry = commandSelection.first, entry.isPackage { navigateInActivePane(entry.url) } }

    @objc func openFolder(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Open Folder"
        panel.beginSheetModal(for: window!) { [weak self] response in
            if response == .OK, let url = panel.url { self?.navigateInActivePane(url) }
        }
    }
    func open(_ entry: FileEntry) {
        guard fileCommandsAllowed, commandBrowser.entries.contains(where: { $0.url == entry.url }) || commandSelection.contains(where: { $0.url == entry.url }) else { return }
        if entry.canBrowse { navigateInActivePane(entry.url) }
        else if NSWorkspace.shared.open(entry.url) { application.recordRecent(entry.url) }
        else { showError(NSError(domain: "MacExplorer", code: 1, userInfo: [NSLocalizedDescriptionKey: "No application could open \(entry.name). Use Open With to choose one."])) }
    }
    func navigateInActivePane(_ url: URL) {
        if secondaryIsActive, let companion { companion.navigate(url) } else { navigate(url) }
    }
    @objc func openSelection(_ sender: Any?) { guard fileCommandsAllowed else { return }; commandSelection.forEach { open($0) } }
    @objc func revealInFinder(_ sender: Any?) { guard fileCommandsAllowed else { return }; NSWorkspace.shared.activateFileViewerSelecting(commandSelection.map(\.url)) }
    @objc func copyPath(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        let paths = commandSelection.isEmpty ? [commandLocation?.path].compactMap { $0 } : commandSelection.map { $0.url.path }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
    }
    @objc func openTerminal(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        openTerminalApplication(application.terminalURL)
    }
    @objc func shareItems(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        guard !commandSelection.isEmpty else { return }
        NSSharingServicePicker(items: commandSelection.map(\.url)).show(relativeTo: commandBrowser.view.bounds, of: commandBrowser.view, preferredEdge: .minY)
    }

    func promptName(_ title: String, initial: String, initialSelection: NSRange? = nil,
                    submit: @escaping (String) -> Void) {
        guard fileCommandsAllowed else { return }
        let identity = commandIdentity
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field: NSTextField
        if let initialSelection {
            let renameField = RenameNameField(string: initial)
            renameField.initialSelection = initialSelection
            field = renameField
        } else {
            field = NSTextField(string: initial)
        }
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        field.setAccessibilityLabel("Name")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        fileCommandSheet(alert, window!) { [weak self] response in
            guard response == .alertFirstButtonReturn, self?.isCurrentCommand(identity) == true else { return }
            submit(field.stringValue)
        }
        if initialSelection == nil { field.selectText(nil) }
    }

    @objc func newFile(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        let template = (sender as? NSMenuItem)?.representedObject as? FileTemplate ?? .text
        guard let current = commandLocation, !application.isOperating else { return }
        promptName("New \(template.rawValue)", initial: template.filename) { [weak self] name in
            guard let self else { return }
            self.application.runOperation { [weak self, operations = self.application.operations] in
                let action = try await operations.createFile(in: current, name: name, contents: template.contents)
                self?.application.undoStack.append([action])
                self?.selectAfterListing = [current.appendingPathComponent(name)]
            }
        }
    }

    private func startGitUpdates() {
        gitTimer?.invalidate()
        gitTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in if self?.window?.isVisible == true, NSApp.isActive { self?.refreshGit(nil) } }
        }
    }
    @objc func refreshGit(_ sender: Any?) {
        guard let folder = history.current, gitTask == nil, !application.ejecting.contains(where: { folder.isWithin($0) }) else { return }
        let identity = UUID()
        gitRequestIdentity = identity
        gitTask = Task { [weak self, gitReader] in
            defer { if self?.gitRequestIdentity == identity { self?.gitTask = nil } }
            do {
                let snapshot = try await gitReader(folder)
                guard !Task.isCancelled, let self, self.gitRequestIdentity == identity, self.history.current == folder else { return }
                self.gitSnapshot = snapshot
                self.address.updateGit(snapshot)
                self.browser.updateGit(snapshot)
                if !self.isClosed, !self.secondaryIsActive, self.history.location.scopedTag == nil {
                    self.inspector.update(self.browser.selected, git: snapshot)
                }
            } catch {
                if !Task.isCancelled, let self, self.gitRequestIdentity == identity, self.history.current == folder { self.address.updateGit(nil, error: error.localizedDescription) }
            }
        }
    }
    @objc func newFolder(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        guard let current = commandLocation, !application.isOperating else { return }
        promptName("New Folder", initial: "Untitled Folder") { [weak self] name in
            guard let self else { return }
            self.application.runOperation { [weak self, operations = self.application.operations] in
                let action = try await operations.createFolder(in: current, name: name)
                self?.application.undoStack.append([action])
            }
        }
    }
    @objc func renameItem(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        guard !application.isOperating else { return }
        if commandSelection.count > 1 {
            batchRenameItems(sender)
            return
        }
        guard commandSelection.count == 1 else { return }
        let item = commandSelection[0]
        let extensionLength = (item.name as NSString).pathExtension.utf16.count
        let fullLength = item.name.utf16.count
        let stemLength = fullLength - extensionLength - 1
        let selectedLength = !item.isDirectory && extensionLength > 0 && stemLength > 0
            ? stemLength : fullLength
        promptName("Rename \(item.name)", initial: item.name,
                   initialSelection: NSRange(location: 0, length: selectedLength)) { [weak self] name in
            guard let self else { return }
            self.application.runOperation { [weak self, operations = self.application.operations] in
                let action = try await operations.rename(item.url, to: name)
                self?.application.undoStack.append([action])
            }
        }
    }
    @objc func copy(_ sender: Any?) {
        writeSelectionToClipboard(cut: false)
    }
    @objc func cut(_ sender: Any?) {
        writeSelectionToClipboard(cut: true)
    }
    private func writeSelectionToClipboard(cut: Bool) {
        guard fileCommandsAllowed else { return }
        let urls = commandSelection.map(\.url)
        guard !urls.isEmpty else { return }
        do { try application.cutClipboard.write(urls, cut: cut) }
        catch { showError(error) }
        validateCommands()
    }
    @objc func paste(_ sender: Any?) { paste(forceMove: false) }
    @objc func movePastedItems(_ sender: Any?) { paste(forceMove: true) }
    private func paste(forceMove: Bool) {
        guard fileCommandsAllowed else { return }
        guard let current = commandLocation, let paste = application.cutClipboard.capturePaste(forceMove: forceMove) else { return }
        transfer(paste.urls, to: current, mode: paste.mode, clipboardPaste: paste)
    }
    @objc func duplicateItems(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        guard let current = commandLocation else { return }
        transfer(commandSelection.map(\.url), to: current, mode: .copy, keepBoth: true)
    }

    func transfer(_ urls: [URL], to destination: URL, mode: TransferMode, keepBoth: Bool = false,
                  clipboardPaste: CutClipboard.Paste? = nil) {
        guard fileCommandsAllowed, !urls.isEmpty, !application.isOperating else { return }
        let application = application
        application.runOperation { [weak self, operations = application.operations] in
            if let clipboardPaste {
                guard clipboardPaste.urls == urls, clipboardPaste.mode == mode,
                      application.cutClipboard.isCurrent(clipboardPaste) else { return }
            }
            let result = try await operations.transfer(urls, to: destination, mode: mode, collision: { [weak self] source, target in
                if keepBoth { return .keepBoth }
                return await self?.resolveCollision(source, target) ?? .cancel
            }, progress: { record in await application.updateOperation(record) })
            if !result.undo.isEmpty { application.undoStack.append(result.undo) }
            application.updateOperation(result.record)
            if result.record.failed > 0 { application.showActivity(nil) }
            if let clipboardPaste { try application.cutClipboard.complete(clipboardPaste, items: result.record.items) }
        }
    }
    private func resolveCollision(_ source: URL, _ destination: URL) async -> CollisionChoice {
        let alert = NSAlert()
        alert.messageText = "\(destination.lastPathComponent) already exists"
        alert.informativeText = "Source: \(source.path)\nDestination: \(destination.path)\nReplace moves the previous destination to Trash."
        for title in ["Keep Both", "Skip", "Replace", "Cancel Transfer"] { alert.addButton(withTitle: title) }
        let response = await alert.beginSheetModal(for: window!)
        switch response.rawValue {
        case 1000: return .keepBoth
        case 1001: return .skip
        case 1002: return .replace
        default: return .cancel
        }
    }
    @objc func trashItems(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        let urls = commandSelection.map(\.url)
        guard !urls.isEmpty, !application.isOperating else { return }
        let alert = NSAlert()
        let identity = commandIdentity
        alert.messageText = "Move \(urls.count) \(urls.count == 1 ? "item" : "items") to Trash?"
        alert.informativeText = urls.map(\.lastPathComponent).joined(separator: "\n")
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        fileCommandSheet(alert, window!) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self, self.isCurrentCommand(identity) else { return }
            let application = self.application
            application.runOperation { [operations = application.operations] in
                let result = try await operations.trash(urls)
                if !result.undo.isEmpty { application.undoStack.append(result.undo) }
                application.updateOperation(result.record)
                if result.record.failed > 0 { application.showActivity(nil) }
            }
        }
    }
    var presentFileUndoReport: ((FileUndoSessionReport) -> Void)?

    @objc func undoOperation(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        guard let actions = application.undoStack.last, !application.isOperating else { return }
        let application = application
        if actions.contains(where: { $0.tagReceipt != nil }) {
            let origin = captureTagEditOrigin(requireSelection: false)
            let secondary = secondaryIsActive
            let pane = secondary ? companion : nil
            let owner = commandBrowser
            let route = commandRoute
            let identity = commandIdentity
            let urls = owner.selected.map(\.url)
            let originatingWindow = window
            let deliveryIsCurrent = { [weak self, weak pane, weak owner, weak originatingWindow] in
                guard let self, let owner, let originatingWindow, !self.isClosed,
                      self.window === originatingWindow, owner.selected.map(\.url) == urls else { return false }
                if secondary {
                    guard let pane, self.companion === pane, !pane.isClosed else { return false }
                    return pane.navigationIdentity == identity && pane.route == route
                }
                return self.browser === owner && self.navigationIdentity == identity && self.history.location == route
            }
            application.runOperation(refreshAll: false) { [weak self, operations = application.operations] in
                do {
                    let result = try await operations.undoTags(actions, isCancelled: { Task.isCancelled })
                    application.retainTagUndoOutcome(result)
                    let messages = zip(actions.reversed(), result.results).compactMap { action, outcome -> String? in
                        guard outcome.outcome != .changed && outcome.outcome != .unchanged else { return nil }
                        let name = action.tagReceipt?.snapshot.logicalURL.lastPathComponent ?? action.title
                        return "\(name): \(tagEditOutcomeMessage(outcome))"
                    }
                    guard deliveryIsCurrent() else { return }
                    let message = messages.isEmpty ? nil : messages.joined(separator: "\n")
                    if let origin {
                        self?.deliverTagOutcome(message, origin: origin, success: "Tag Undo finished.")
                    } else {
                        owner.status.stringValue = message ?? "Tag Undo finished."
                        if let message { self?.presentTagError(NSError(domain: "Tags", code: 1, userInfo: [NSLocalizedDescriptionKey: message])) }
                    }
                } catch {
                    if deliveryIsCurrent() { self?.presentTagError(error) }
                }
            }
        } else {
            let originatingWindow = window
            let originatingBrowser = commandBrowser
            application.runOperation { [weak self, weak originatingWindow, weak originatingBrowser] in
                let report = await application.reportFileUndo(actions)
                let retained = application.reconcileFileUndo(report, captured: actions)
                guard let retained else { return }
                guard let self, !self.isClosed, let originatingWindow,
                      self.window === originatingWindow else {
                    application.showActivity(nil)
                    return
                }
                originatingBrowser?.status.stringValue = retained.summary
                if let present = self.presentFileUndoReport { present(retained) }
                else {
                    let alert = NSAlert()
                    alert.messageText = retained.title
                    alert.informativeText = retained.message
                    alert.addButton(withTitle: "OK")
                    alert.addButton(withTitle: "Show Activity")
                    self.fileCommandSheet(alert, originatingWindow) { response in
                        if response == .alertSecondButtonReturn { application.showActivity(nil) }
                    }
                }
            }
        }
    }
    @objc func showActivity(_ sender: Any?) { application.showActivity(sender) }
    @objc func quickLook(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        quickLookURLs = commandSelection.map(\.url)
        guard !quickLookURLs.isEmpty else { return }
        let panel = quickLookPanelAccess.create()!
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }
    private func followQuickLookSelection() {
        guard fileCommandsAllowed, quickLookURLs.count == 1 else { return }
        let selection = commandSelection
        guard selection.count == 1, let url = selection.first?.url, quickLookURLs[0] != url,
              let panel = quickLookPanelAccess.existing(), panel.isVisible,
              panel.currentController as AnyObject? === self, panel.dataSource === self else { return }
        quickLookURLs = [url]
        panel.reloadData()
    }
    @objc func arrangePanesHorizontally(_ sender: Any?) { paneSplit.splitView.isVertical = false; application.saveSession() }
    @objc func arrangePanesVertically(_ sender: Any?) { paneSplit.splitView.isVertical = true; application.saveSession() }
    @objc func swapPanes(_ sender: Any?) {
        guard let companion else { return }
        let other = companion.route
        let current = history.location
        let options = self.options
        let mode = browser.viewMode
        self.options = companion.options; browser.viewMode = companion.browser.viewMode
        companion.options = options; companion.browser.viewMode = mode
        navigate(other)
        companion.navigate(current)
    }
    @objc func openFolderInPane(_ sender: Any?) {
        guard fileCommandsAllowed else { return }
        guard let entry = commandSelection.first, entry.canBrowse else { return }
        if companion == nil { openCompanion(entry.url) } else { companion?.navigate(entry.url) }
    }
    func showPaneDrop(at screenPoint: NSPoint) {
        let point = paneSplit.view.convert(window!.convertPoint(fromScreen: screenPoint), from: nil)
        let bounds = paneSplit.view.bounds
        let x = (point.x - bounds.minX) / max(1, bounds.width)
        let y = (point.y - bounds.minY) / max(1, bounds.height)
        let side = min(x, 1 - x) < min(y, 1 - y)
        var frame = bounds
        if side { frame.size.width *= 0.5; if x > 0.5 { frame.origin.x += frame.width } }
        else { frame.size.height *= 0.5; if y > 0.5 { frame.origin.y += frame.height } }
        let indicator = paneDropIndicator ?? NSView()
        indicator.wantsLayer = true
        indicator.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
        indicator.layer?.borderColor = NSColor.controlAccentColor.cgColor
        indicator.layer?.borderWidth = 2
        indicator.frame = frame.insetBy(dx: 2, dy: 2)
        if indicator.superview == nil { paneSplit.view.addSubview(indicator, positioned: .above, relativeTo: nil) }
        paneDropIndicator = indicator
    }
    func hidePaneDrop() { paneDropIndicator?.removeFromSuperview(); paneDropIndicator = nil }
    func acceptTabInPane(_ source: ExplorerWindow, at screenPoint: NSPoint) {
        let point = paneSplit.view.convert(window!.convertPoint(fromScreen: screenPoint), from: nil)
        let x = point.x / max(1, paneSplit.view.bounds.width)
        let y = point.y / max(1, paneSplit.view.bounds.height)
        let side = min(x, 1 - x) < min(y, 1 - y)
        if companion == nil { openCompanion(source.history.location) }
        else { companion?.navigate(source.history.location) }
        companion?.options = source.options
        companion?.browser.viewMode = source.browser.viewMode
        paneSplit.splitView.isVertical = side
        if (side && x < 0.5) || (!side && y > 0.5) { swapPanes(nil) }
        hidePaneDrop()
        if source !== self { source.window?.performClose(nil) }
        window?.makeKeyAndOrderFront(nil); application.saveSession()
    }
    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool {
        MainActor.assumeIsolated { fileCommandsAllowed }
    }
    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { if fileCommandsAllowed { panel.dataSource = self; panel.delegate = self } }
    }
    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { panel.dataSource = nil; panel.delegate = nil }
    }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { quickLookURLs.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { quickLookURLs[index] as NSURL }

    func showError(_ error: Error) { NSAlert(error: error).beginSheetModal(for: window!) }
    func validateCommands() {
        commandBar?.update(hasLocation: commandLocation != nil, selectionCount: commandSelection.count,
                           canPaste: application.cutClipboard.capturePaste() != nil,
                           isOperating: application.isOperating || !application.ejecting.isEmpty)

    }
    private func canPerform(_ action: Selector?) -> Bool {
        if commandRoute.scopedTag != nil {
            let routeActions: Set<Selector> = [#selector(goBack(_:)), #selector(goForward(_:)), #selector(goHome(_:)),
                #selector(refresh(_:)), #selector(refreshActivePane(_:)), #selector(editAddress(_:)), #selector(openFolder(_:)),
                #selector(showCommandPalette(_:)), #selector(toggleDualPane(_:)), #selector(swapPanes(_:)),
                #selector(arrangePanesHorizontally(_:)), #selector(arrangePanesVertically(_:)),
                #selector(toggleSidebar(_:)), #selector(toggleInspector(_:)), #selector(togglePreviewPane(_:)),
                #selector(toggleCompactOverlay(_:)), #selector(showActivity(_:)), #selector(customizeToolbar(_:)), #selector(connectToServer(_:))]
            guard let action, routeActions.contains(action) else { return false }
        }
        if action == #selector(toggleCompactOverlay(_:)) { return window?.styleMask.contains(.fullScreen) == false }
        let selected = commandSelection
        let current = commandLocation
        let operating = application.isOperating || !application.ejecting.isEmpty
        switch action {
        case #selector(selectAllItems(_:)), #selector(invertSelection(_:)): return current != nil && !commandBrowser.entries.isEmpty
        case #selector(clearSelection(_:)): return !selected.isEmpty
        case #selector(goBack(_:)): return secondaryIsActive ? companion?.canGoBack == true : history.canGoBack
        case #selector(goForward(_:)): return secondaryIsActive ? companion?.canGoForward == true : history.canGoForward
        case #selector(goUp(_:)): return current != nil && current!.path != "/"
        case #selector(focusSearch(_:)), #selector(pinFolder(_:)), #selector(refreshGit(_:)), #selector(filterTag(_:)): return current != nil
        case #selector(openTerminal(_:)), #selector(openInTerminalApp(_:)): return current != nil || !selected.isEmpty
        case #selector(showDetails(_:)), #selector(showIcons(_:)), #selector(showGallery(_:)), #selector(chooseLayout(_:)), #selector(showLayoutPicker(_:)), #selector(changeIconGrouping(_:)), #selector(changeDateGrouping(_:)): return current != nil
        case #selector(changeGroupDirection(_:)): return current != nil && commandBrowser.iconGrouping != .none
        case #selector(compressItems(_:)): return !selected.isEmpty && current != nil && !operating
        case #selector(extractArchive(_:)): return selected.count == 1 && selected[0].url.pathExtension.lowercased() == "zip" && !selected[0].isDirectory && current != nil && !operating
        case #selector(batchRenameItems(_:)): return selected.count > 1 && !operating
        case #selector(unpinFolder(_:)): return current != nil && application.favorites.contains(current!)
        case #selector(renameItem(_:)): return !selected.isEmpty && !operating
        case #selector(calculateChecksum(_:)): return selected.count == 1 && !selected[0].isDirectory
        case #selector(showProperties(_:)): return !selected.isEmpty
        case #selector(openFolderInPane(_:)): return selected.count == 1 && selected[0].canBrowse
        case #selector(swapPanes(_:)), #selector(arrangePanesHorizontally(_:)), #selector(arrangePanesVertically(_:)): return companion != nil
        case #selector(newFolder(_:)), #selector(newFile(_:)): return current != nil && !operating
        case #selector(editTags(_:)), #selector(toggleTag(_:)): return !selected.isEmpty && !operating
        case #selector(paste(_:)), #selector(movePastedItems(_:)): return current != nil && !operating && application.cutClipboard.capturePaste() != nil
        case #selector(duplicateItems(_:)): return !selected.isEmpty && !operating && current != nil
        case #selector(trashItems(_:)), #selector(cut(_:)): return !selected.isEmpty && !operating
        case #selector(copy(_:)), #selector(shareItems(_:)), #selector(openSelection(_:)), #selector(openWith(_:)), #selector(revealInFinder(_:)), #selector(quickLook(_:)): return !selected.isEmpty
        case #selector(showPackageContents(_:)): return selected.count == 1 && selected[0].isPackage
        case #selector(undoOperation(_:)): return !application.undoStack.isEmpty && !operating
        default: return true
        }
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(toggleCompactOverlay(_:)):
            item.title = isCompactOverlay ? "Exit Compact Overlay" : "Enter Compact Overlay"
            item.state = isCompactOverlay ? .on : .off
        case #selector(changeSort(_:)):
            guard let raw = item.representedObject as? String, let field = SortField(rawValue: raw) else { item.state = .off; return false }
            item.state = field == commandOptions.sort ? .on : .off
        case #selector(toggleInspector(_:)): item.state = inspectorItem.isCollapsed ? .off : .on
        case #selector(togglePreviewPane(_:)): item.state = previewPaneItem.isCollapsed ? .off : .on
        case #selector(toggleSidebar(_:)): item.state = splits.splitViewItems[0].isCollapsed ? .off : .on
        case #selector(toggleDualPane(_:)): item.state = companion == nil ? .off : .on
        case #selector(toggleHidden(_:)): item.state = commandOptions.showHidden ? .on : .off
        case #selector(toggleFoldersFirst(_:)): item.state = commandOptions.foldersFirst ? .on : .off
        case #selector(toggleDescending(_:)): item.state = commandOptions.ascending ? .off : .on
        case #selector(toggleRecursive(_:)): item.state = commandOptions.recursive ? .on : .off
        case #selector(showDetails(_:)): item.state = commandBrowser.viewMode == .details ? .on : .off
        case #selector(showIcons(_:)): item.state = commandBrowser.viewMode == .icons ? .on : .off
        case #selector(showGallery(_:)): item.state = commandBrowser.viewMode == .gallery ? .on : .off
        case #selector(changeIconGrouping(_:)):
            let grouping: FileBrowser.IconGrouping?
            if let raw = item.representedObject as? String { grouping = FileBrowser.IconGrouping(rawValue: raw) }
            else { grouping = FileBrowser.IconGrouping.allCases.indices.contains(item.tag) ? FileBrowser.IconGrouping.allCases[item.tag] : nil }
            guard let grouping else { item.state = .off; return false }
            item.state = grouping == commandBrowser.iconGrouping ? .on : .off
        case #selector(changeDateGrouping(_:)):
            guard let selection = item.representedObject as? [String: String],
                  let raw = selection["group"], let grouping = FileGrouping(rawValue: raw), grouping.isDate,
                  let rawUnit = selection["unit"], let unit = FileGroupDateUnit(rawValue: rawUnit) else { item.state = .off; return false }
            item.state = grouping == commandBrowser.iconGrouping && unit == commandBrowser.groupDateUnit ? .on : .off
        case #selector(changeGroupDirection(_:)):
            guard let raw = item.representedObject as? String, let direction = FileGroupDirection(rawValue: raw) else { item.state = .off; return false }
            item.state = direction == commandBrowser.groupDirection ? .on : .off
        case #selector(chooseLayout(_:)): item.state = item.representedObject as? String == commandBrowser.viewMode.rawValue ? .on : .off
        case #selector(toggleCompact(_:)): item.state = commandBrowser.table.rowHeight == 23 ? .on : .off
        case #selector(toggleExtensions(_:)): item.state = UserDefaults.standard.bool(forKey: "hideExtensions") ? .off : .on
        case #selector(changeKind(_:)): item.state = KindFilter.allCases[item.tag] == commandOptions.kind ? .on : .off
        case #selector(changeDateFilter(_:)): item.state = (commandOptions.modifiedWithinDays ?? 0) == item.tag ? .on : .off
        case #selector(filterTag(_:)): item.state = commandOptions.tag == item.representedObject as? String ? .on : .off
        default: break
        }
        return canPerform(item.action)
    }
    func windowDidBecomeKey(_ notification: Notification) {
        if commandRoute.scopedTag != nil { clearFilePresentation() }
        application.hideOtherTabs(in: group, except: window!)
        validateCommands()
        application.refreshTabHeaders()
        updateChromeAlignment()
        headerTabs.updateActivation()
    }
    func windowDidResignKey(_ notification: Notification) { headerTabs.updateActivation() }
    func windowDidResize(_ notification: Notification) {
        headerTabs.needsLayout = true
        updateChromeAlignment()
        validateCommands()
    }
    func windowDidMove(_ notification: Notification) { application.saveSession() }
    func windowDidEndLiveResize(_ notification: Notification) { application.saveSession() }
    func windowWillEnterFullScreen(_ notification: Notification) { leaveCompactOverlay() }
    func windowDidEnterFullScreen(_ notification: Notification) { updateChromeAlignment() }
    func windowDidExitFullScreen(_ notification: Notification) { updateChromeAlignment(); application.saveSession() }
    func windowWillClose(_ notification: Notification) {
        guard !isClosed else { return }
        browser.revokeAutomaticDetailsFitListing()
        isClosed = true
        cancelTagPreparation()
        inspector.closePresentation()
        filePreview.closePresentation()
        browser.gitCommitDetails.stop()
        navigationIdentity = UUID()
        scopedTagSearch.stop()
        clearFilePresentation()
        address.cancelPendingWork()
        sidebar.cancelPendingNavigation()
        companion?.closePane()
        headerTabs.stopTracking()
        listingTask?.cancel()
        browser.revokeDetailsTagActions()
        pendingListingRequest = nil
        generation = UUID()
        watcherGeneration = UUID()
        watcherLocation = nil
        searchTask?.cancel()
        gitTask?.cancel()
        gitTimer?.invalidate()
        watcher?.cancel()
        watcher = nil
        application.remove(self)
    }
}
