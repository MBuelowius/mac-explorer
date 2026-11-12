import AppKit
import ExplorerCore
import Darwin

typealias DirectoryReadOperation = @Sendable (URL, BrowseOptions, @escaping @Sendable (DirectorySnapshot) async -> Void) async throws -> Void

@MainActor
final class PaneSearchField: NSSearchField {
    var activate: (() -> Void)?

    override func becomeFirstResponder() -> Bool {
        guard super.becomeFirstResponder() else { return false }
        activate?()
        return true
    }
}

@MainActor
final class CompanionPane: NSViewController, NSTextFieldDelegate, NSSearchFieldDelegate {
    let browser: FileBrowser
    let scopedTagSearch: ScopedTagSearchController
    private let content = NSView()
    private let fileActions = NSStackView()
    private(set) var navigationIdentity = UUID()
    var isDetailsTagOwnerCurrent: () -> Bool = { false }
    private var stopped = false
    private(set) var isClosed = false
    private(set) var isDeliveringSelection = false
    var options = BrowseOptions()
    var tagSelectionActive = false
    var restoreGrouping: ((URL) -> Void)?
    var columnSettings: (() -> ExplorerSettingsValues)?
    let address = AddressBar()
    private let search = PaneSearchField()
    private let layouts = NSPopUpButton()
    var readDirectory: DirectoryReadOperation = { [reader = DirectoryReader()] url, options, receive in
        try await reader.read(url, options: options, receive: receive)
    }
    private(set) var task: Task<Void, Never>?
    var gitReader: @Sendable (URL) async throws -> GitSnapshot? = { _ in nil }
    var gitFolderExcluded: (URL) -> Bool = { _ in false }
    private(set) var gitTask: Task<Void, Never>?
    private(set) var gitSnapshot: GitSnapshot?
    private var gitRequestIdentity = UUID()
    private var gitTimer: Timer?
    private var acceptedGitFolder: URL?
    private var acceptedGitSearch = false
    private var gitNavigationPending = false
    private var pendingFolder: URL?
    private var gitRefreshPending = false
    private var watcher: (any DispatchSourceFileSystemObject)?
    private var watcherGeneration = UUID()
    private var watcherLocation: URL?
    private var installedWatcherCallback: (@MainActor () -> Task<Void, Never>)?
    // A live installation is observable without relying on DispatchSource event timing.
    var watcherInstallation: (location: URL, generation: UUID, callback: @MainActor () -> Task<Void, Never>)? {
        guard let watcher, !watcher.isCancelled, let watcherLocation, let installedWatcherCallback else { return nil }
        return (watcherLocation, watcherGeneration, installedWatcherCallback)
    }
    private var generation = UUID()
    private var acceptedListingGeneration: UUID?
    private var pendingListingRequest: (token: UUID, destination: URL)?
    private(set) var history = NavigationHistory()
    private var hasLocation = false
    var location: URL? { history.current }
    var hasPendingListingRequest: Bool { pendingListingRequest != nil }
    var canEditDetailsColumns: Bool { !isClosed && !stopped && location != nil }
    var route: NavigationHistory.Location { history.location }
    var canGoBack: Bool { history.canGoBack }
    var canGoForward: Bool { history.canGoForward }
    var selected: [URL] { browser.selected.map(\.url) }
    var transfer: (([URL], URL, TransferMode) -> Void)?
    var primarySelection: (() -> [URL])?
    var primaryLocation: (() -> URL?)?
    var changed: (() -> Void)?
    var activate: (() -> Void)?
    var selectionChanged: (([FileEntry]) -> Void)?
    var reportError: ((Error) -> Void)?
    var openFile: ((FileEntry) -> Void)?
    var preview: (() -> Void)?
    var rename: (() -> Void)?
    var adaptLayout: (([FileEntry], URL) -> Void)?
    var receiveDrop: (([URL], URL, NSEvent.ModifierFlags, NSDragOperation) -> Bool)?

    init(queryFactory: @escaping ScopedTagSearchController.QueryFactory = { TagMetadataQuery() },
         standardLocations: @escaping @MainActor () -> [(String, URL)] = { HomeLocations.standard },
         finderDispatch: @escaping ([URL]) -> Void = { NSWorkspace.shared.activateFileViewerSelecting($0) },
         commitFactory: GitCommitDetails.Factory = { GitCommitDetails.make() }) {
        browser = FileBrowser(commitFactory: commitFactory)
        scopedTagSearch = ScopedTagSearchController(queryFactory: queryFactory, finderDispatch: finderDispatch)
        super.init(nibName: nil, bundle: nil)
        browser.home.standardLocations = standardLocations
        scopedTagSearch.isCurrentRoute = { [weak self] scope in self?.route == .scopedTag(scope) && self?.stopped == false }
        scopedTagSearch.activate = { [weak self] in self?.activate?() }
        scopedTagSearch.refresh = { [weak self] in self?.refresh() }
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
    }

    required init?(coder: NSCoder) { fatalError("Programmatic companion pane") }

    isolated deinit { gitTask?.cancel(); gitTimer?.invalidate() }

    override func loadView() {
        view = NSView()
        address.setNavigationTarget(self, back: #selector(goBack), forward: #selector(goForward), up: #selector(goUp), refresh: #selector(refresh), homeFolder: true)
        address.navigate = { [weak self] url in self?.activate?(); self?.navigate(url) }
        address.jumpHistory = { [weak self] snapshot, direction, distance in
            guard let self, self.history == snapshot else { return }
            var proposed = snapshot
            guard proposed.go(direction, distance: distance) else { return }
            self.activate?()
            self.navigate(proposed.location, proposedHistory: proposed)
        }
        address.invalid = { [weak self] error in self?.reportError?(error) }
        address.search = { [weak self] query in
            guard let self, let location = self.location else { return }
            self.activate?()
            self.options.query = query
            self.search.stringValue = query
            self.navigate(location, refresh: true)
        }
        let navigation = address
        search.placeholderString = "Search second pane"; search.setAccessibilityLabel("Search second pane")
        search.activate = { [weak self] in self?.activate?() }
        search.delegate = self; search.sendsSearchStringImmediately = true
        layouts.setAccessibilityLabel("Second pane layout")
        for mode in FileBrowser.ViewMode.allCases { layouts.addItem(withTitle: mode.rawValue.capitalized); layouts.lastItem?.representedObject = mode.rawValue }
        layouts.selectItem(withTitle: browser.viewMode.rawValue.capitalized)
        browser.viewModeChanged = { [weak self] mode in self?.layouts.selectItem(withTitle: mode.rawValue.capitalized) }
        layouts.target = self; layouts.action = #selector(changeLayout)
        let tools = NSStackView(views: [layouts, search]); tools.spacing = 8
        addChild(browser)
        addChild(scopedTagSearch)
        for child in [browser.view, scopedTagSearch.view] {
            child.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(child)
            NSLayoutConstraint.activate([
                child.leadingAnchor.constraint(equalTo: content.leadingAnchor), child.trailingAnchor.constraint(equalTo: content.trailingAnchor),
                child.topAnchor.constraint(equalTo: content.topAnchor), child.bottomAnchor.constraint(equalTo: content.bottomAnchor)
            ])
        }
        scopedTagSearch.view.isHidden = true
        browser.open = { [weak self] entry in
            guard let self, self.route.scopedTag == nil, !self.stopped else { return }
            self.activate?()
            if entry.canBrowse { self.navigate(entry.url) } else { self.openFile?(entry) }
        }
        browser.home.navigate = { [weak self] in self?.navigate($0) }
        browser.selectionChanged = { [weak self] entries in
            guard let self, self.route.scopedTag == nil, !self.stopped else { return }
            let wasDelivering = self.isDeliveringSelection
            self.isDeliveringSelection = true
            defer { self.isDeliveringSelection = wasDelivering }
            if !self.browser.isDeliveringListingRefresh,
               let responder = self.view.window?.firstResponder as? NSView, responder.isDescendant(of: self.browser.view) { self.activate?() }
            self.selectionChanged?(entries)
        }
        browser.sortChanged = { [weak self] field, ascending in
            guard let self, self.location != nil, !self.stopped else { return }
            self.options.sort = field; self.options.ascending = ascending; self.refresh()
        }
        browser.table.rename = { [weak self] in
            guard let self, self.route.scopedTag == nil, !self.stopped else { return }
            self.activate?(); self.rename?()
        }
        browser.table.preview = { [weak self] in
            guard let self, self.route.scopedTag == nil, !self.stopped else { return }
            self.activate?(); self.preview?()
        }
        browser.collection.rename = browser.table.rename; browser.collection.preview = browser.table.preview
        browser.receiveDrop = { [weak self] urls, target, flags, mask in
            guard let self, self.route.scopedTag == nil, !self.stopped, let location = target ?? self.location else { return false }
            self.activate?()
            return self.receiveDrop?(urls, location, flags, mask) ?? false
        }
        browser.springOpen = { [weak self] url in
            guard let self, self.route.scopedTag == nil, !self.stopped else { return }
            self.navigate(url)
        }
        let copyIn = NSButton(title: "Copy Here", target: self, action: #selector(copyHere))
        copyIn.toolTip = "Copy the selection from the main pane into this folder"
        let moveIn = NSButton(title: "Move Here", target: self, action: #selector(moveHere))
        moveIn.toolTip = "Move the selection from the main pane into this folder"
        let copyOut = NSButton(title: "Copy to Main", target: self, action: #selector(copyToMain))
        let moveOut = NSButton(title: "Move to Main", target: self, action: #selector(moveToMain))
        let actions = fileActions
        for button in [copyIn, moveIn, copyOut, moveOut] { actions.addArrangedSubview(button) }
        actions.spacing = 6
        for child in [navigation, tools, content, actions] { child.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(child) }
        NSLayoutConstraint.activate([
            navigation.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8), navigation.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8), navigation.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            tools.topAnchor.constraint(equalTo: navigation.bottomAnchor, constant: 8), tools.leadingAnchor.constraint(equalTo: navigation.leadingAnchor), tools.trailingAnchor.constraint(equalTo: navigation.trailingAnchor),
            content.topAnchor.constraint(equalTo: tools.bottomAnchor, constant: 8), content.leadingAnchor.constraint(equalTo: view.leadingAnchor), content.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            actions.topAnchor.constraint(equalTo: content.bottomAnchor, constant: 6), actions.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8), actions.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -8), actions.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8)
        ])
    }

    func navigate(_ destination: NavigationHistory.Location, proposedHistory: NavigationHistory? = nil, refresh: Bool = false) {
        guard !isClosed else { return }
        if case .folder(let url) = destination { navigate(url, proposedHistory: proposedHistory, refresh: refresh); return }
        loadViewIfNeeded()
        stop()
        stopped = false
        if let proposedHistory { history = proposedHistory }
        else if !hasLocation { history = NavigationHistory(initialLocation: destination) }
        else { history.visit(destination) }
        hasLocation = true
        tagSelectionActive = false
        search.stringValue = ""
        search.isEnabled = false
        layouts.isEnabled = false
        fileActions.isHidden = destination.scopedTag != nil
        address.display(destination)
        address.updateNavigation(history)
        if let scope = destination.scopedTag {
            browser.suspendFolderSurface()
            scopedTagSearch.view.isHidden = false
            scopedTagSearch.start(scope)
        } else {
            scopedTagSearch.view.isHidden = true
            browser.resumeFolderSurface()
            browser.displayHome(application: NSApp.delegate as! ExplorerApp)
        }
        selectionChanged?([])
        changed?()
    }

    func navigate(_ url: URL, proposedHistory: NavigationHistory? = nil, refresh: Bool = false) {
        guard !isClosed else { return }
        loadViewIfNeeded()
        navigationIdentity = UUID()
        stopped = false
        if let scope = route.scopedTag { scopedTagSearch.unavailable(scope, reason: "Search stopped because another location was requested.") }
        else { scopedTagSearch.stop() }
        address.cancelPendingWork()
        let retainedWindowID = view.window.map { ObjectIdentifier($0) }
        let retainedFolder = location
        let retainedListing = acceptedListingGeneration
        let retainedRowsAreCurrent = browser.retainedDetailsTagRowsAreCurrent(listing: retainedListing)
        let token = beginListingRequest(for: url)
        let restoreColumns = location?.standardizedFileURL != url.standardizedFileURL || browser.acceptedColumnFolder == nil
        var requestedOptions = options
        if !refresh {
            requestedOptions.query = ""
            requestedOptions.recursive = false
            requestedOptions.kind = .all
            requestedOptions.modifiedWithinDays = nil
            requestedOptions.tag = nil
        }
        let requested = requestedOptions
        browser.status.stringValue = "Loading…"
        let readDirectory = readDirectory
        task = Task { [weak self] in
            let recoverRetainedActions = { [weak self] in
                guard let self, self.generation == token,
                      self.pendingListingRequest?.token == token else { return }
                self.pendingListingRequest = nil
                guard !self.isClosed, !self.stopped, self.isDetailsTagOwnerCurrent(),
                      let retainedWindowID, let currentWindow = self.view.window,
                      ObjectIdentifier(currentWindow) == retainedWindowID,
                      let retainedFolder, let retainedListing,
                      self.acceptedListingGeneration == retainedListing, retainedListing != token,
                      self.route == .folder(retainedFolder), retainedRowsAreCurrent() else { return }
                self.browser.acceptDetailsTagActions()
                self.browser.rebindVisibleDetailsTagActions()
            }
            let finishCancellation = { [weak self] in
                guard let self, self.generation == token, !self.isClosed, !self.stopped else { return }
                recoverRetainedActions()
                self.browser.resumeAcceptedCommitPresentation()
                self.gitNavigationPending = false
                self.pendingFolder = nil
                self.startGitUpdates()
                if let retained = self.location {
                    if self.watcher == nil || self.watcherLocation != retained.standardizedFileURL {
                        self.watch(retained)
                    }
                    self.refreshGit()
                }
                self.browser.status.stringValue = self.acceptedListingGeneration == token
                    ? "\(self.browser.entries.count) items · Listing cancelled · partial results"
                    : "Navigation cancelled"
            }
            do {
                try await readDirectory(url, requested) { snapshot in
                    await MainActor.run {
                        guard let self, self.generation == token, !self.isClosed, !Task.isCancelled else { return }
                        let firstSnapshot = self.acceptedListingGeneration != token
                        self.acceptedListingGeneration = token
                        if firstSnapshot {
                            self.pendingListingRequest = nil
                            self.browser.acceptDetailsTagActions()
                            let folder = url.standardizedFileURL
                            if self.acceptedGitFolder != folder {
                                self.gitSnapshot = nil
                                self.address.updateGit(nil)
                            }
                            self.acceptedGitFolder = folder
                            self.acceptedGitSearch = !requested.query.isEmpty || requested.recursive
                            self.gitNavigationPending = false
                            self.pendingFolder = nil
                        }
                        if firstSnapshot { self.browser.acceptDetailsSearchContext(requested) }
                        if firstSnapshot, restoreColumns, let settings = self.columnSettings?() {
                            self.browser.acceptDetailsColumns(folder: url, explicit: settings.detailsColumnOverride(for: url), defaults: settings.defaultDetailsColumns)
                            self.browser.acceptDetailsWidths(settings.detailsColumnWidths(for: url), defaults: settings.defaultDetailsColumnWidths)
                        }
                        if self.location?.standardizedFileURL != url.standardizedFileURL { self.restoreGrouping?(url) }
                        if !self.hasLocation {
                            self.history = NavigationHistory(initialLocation: .folder(url))
                            self.hasLocation = true
                        } else if let proposedHistory { self.history = proposedHistory }
                        else { self.history.visit(url) }
                        self.options = requested
                        self.search.stringValue = requested.query
                        if !refresh { self.tagSelectionActive = false }
                        self.scopedTagSearch.view.isHidden = true
                        self.browser.resumeFolderSurface()
                        self.search.isEnabled = true
                        self.layouts.isEnabled = true
                        self.fileActions.isHidden = false
                        if self.address.current != url || self.address.scopedTag != nil { self.address.display(.folder(url)) }
                        else { self.address.finish() }
                        if snapshot.finished { self.adaptLayout?(snapshot.entries, url) }
                        self.browser.acceptAutomaticDetailsFitListing()
                        self.browser.display(snapshot.entries, message: snapshot.entries.isEmpty && snapshot.finished ? "No items in this view" : "", directory: url, listingToken: token, commitSearch: !requested.query.isEmpty || requested.recursive, finished: snapshot.finished, requestedOptions: requested, refresh: refresh)
                        FolderAppearance.apply(to: self.browser, folder: url)
                        if firstSnapshot {
                            self.startGitUpdates()
                            self.refreshGit()
                        }
                        let count = self.browser.entries.count
                        self.browser.status.stringValue = "\(count) \(count == 1 ? "item" : "items")" + (snapshot.finished ? "" : " · loading") + (snapshot.skipped > 0 ? " · \(snapshot.skipped) unavailable" : "")
                        self.address.updateNavigation(self.history)
                        if snapshot.finished { self.watch(url); self.changed?() }
                    }
                }
                if Task.isCancelled { finishCancellation() }
            } catch {
                if Task.isCancelled || error is CancellationError {
                    finishCancellation()
                    return
                }
                guard let self, self.generation == token, !self.isClosed, !self.stopped, !Task.isCancelled else { return }
                recoverRetainedActions()
                self.browser.resumeAcceptedCommitPresentation()
                self.gitNavigationPending = false
                self.pendingFolder = nil
                self.startGitUpdates()
                if let retained = self.location,
                   self.watcher == nil || self.watcherLocation != retained.standardizedFileURL {
                    self.watch(retained)
                }
                self.browser.status.stringValue = error.localizedDescription
                self.reportError?(error)
            }
        }
    }
    private func watch(_ url: URL) {
        watcher?.cancel()
        watcher = nil
        let callback = watcherRefreshCallback(for: url) { [weak self] in self?.refresh() }
        let descriptor = Darwin.open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { watcherLocation = nil; return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename, .revoke], queue: .main)
        source.setEventHandler { MainActor.assumeIsolated { _ = callback() } }
        source.setCancelHandler { Darwin.close(descriptor) }; source.resume(); watcher = source
        installedWatcherCallback = callback
    }
    func watcherRefreshCallback(for url: URL, refresh: @escaping @MainActor () -> Void) -> @MainActor () -> Task<Void, Never> {
        installedWatcherCallback = nil
        watcherGeneration = UUID()
        watcherLocation = url.standardizedFileURL
        let watcherToken = watcherGeneration
        return { [weak self] in
            // Refreshes advance the listing generation without necessarily replacing the watcher.
            let requestToken = self?.generation
            return Task { @MainActor [weak self] in
                guard let self, self.watcherGeneration == watcherToken, self.generation == requestToken else { return }
                refresh()
            }
        }
    }

    func beginListingRequest(for url: URL) -> UUID {
        invalidateGitRequest()
        gitNavigationPending = true
        pendingFolder = url.standardizedFileURL
        browser.gitCommitDetails.beginNavigation()
        browser.revokeAutomaticDetailsFitListing()
        if watcherLocation != url.standardizedFileURL {
            watcherGeneration = UUID()
            watcherLocation = nil
            watcher?.cancel()
            watcher = nil
        }
        task?.cancel()
        browser.revokeDetailsTagActions()
        generation = UUID()
        pendingListingRequest = (generation, url.standardizedFileURL)
        return generation
    }

    func canActivateDetailsTag(folder: URL, listing: UUID) -> Bool {
        !isClosed && !stopped && isDetailsTagOwnerCurrent() && pendingListingRequest == nil &&
            browser.detailsTagActionEpoch != nil && acceptedListingGeneration == listing &&
            route == .folder(folder) && browser.acceptedColumnFolder == folder &&
            !browser.isSuspended && !browser.showingHome && !browser.acceptedSearchResults
    }

    func stop() { invalidateGitRequest(); pendingFolder = nil; browser.gitCommitDetails.stop(); browser.revokeAutomaticDetailsFitListing(); stopped = true; navigationIdentity = UUID(); scopedTagSearch.stop(); task?.cancel(); browser.revokeDetailsTagActions(); pendingListingRequest = nil; generation = UUID(); watcherGeneration = UUID(); watcherLocation = nil; watcher?.cancel(); watcher = nil; address.cancelPendingWork() }

    private func invalidateGitRequest() {
        gitRequestIdentity = UUID()
        gitRefreshPending = false
        gitTask?.cancel()
        gitTimer?.invalidate()
        gitTimer = nil
    }

    func drainGitStatus() async {
        invalidateGitRequest()
        await gitTask?.value
    }

    private var gitFolder: URL? {
        guard !isClosed, !stopped, !gitNavigationPending, !acceptedGitSearch,
              let folder = acceptedGitFolder, location?.standardizedFileURL == folder,
              !browser.acceptedSearchResults, !browser.isSuspended, !browser.showingHome,
              !gitFolderExcluded(folder) else { return nil }
        return folder
    }

    private func startGitUpdates() {
        gitTimer?.invalidate()
        gitTimer = nil
        guard gitFolder != nil else { return }
        gitTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                if self?.view.window?.isVisible == true, NSApp.isActive { self?.refreshGit() }
            }
        }
    }

    func refreshGit() {
        guard let folder = gitFolder else { return }
        // Keep one source operation alive even if a provider delays cancellation.
        guard gitTask == nil else {
            if gitTask?.isCancelled == true { gitRefreshPending = true }
            return
        }
        let identity = UUID()
        gitRequestIdentity = identity
        gitRefreshPending = false
        gitTask = Task { [weak self, gitReader] in
            defer {
                if let self {
                    self.gitTask = nil
                    if self.gitRefreshPending { self.refreshGit() }
                }
            }
            do {
                guard !Task.isCancelled, self?.gitRequestIdentity == identity,
                      self?.gitFolder == folder else { return }
                let snapshot = try await gitReader(folder)
                guard !Task.isCancelled, let self, self.gitRequestIdentity == identity,
                      self.gitFolder == folder else { return }
                self.gitSnapshot = snapshot
                self.address.updateGit(snapshot)
                self.browser.updateGit(snapshot)
            } catch {
                guard !Task.isCancelled, let self, self.gitRequestIdentity == identity,
                      self.gitFolder == folder else { return }
                self.address.updateGit(self.gitSnapshot, error: error.localizedDescription)
            }
        }
    }
    func closePane() { isClosed = true; stop() }
    func releaseVolume(_ url: URL) {
        guard !isClosed else { return }
        let acceptedVolumeAffected = location?.isWithin(url) == true
        let pendingVolumeAffected = pendingListingRequest?.destination.isWithin(url) == true
        if let scope = route.scopedTag {
            stop()
            stopped = false
            let reason = scope.roots.contains(where: { $0.isWithin(url) })
                ? "A selected search folder’s volume is unavailable. Reconnect it before refreshing."
                : "A volume changed. Refresh to revalidate the selected search folders."
            scopedTagSearch.unavailable(scope, reason: reason)
        } else if acceptedVolumeAffected || pendingFolder?.isWithin(url) == true || pendingVolumeAffected {
            stop()
            if pendingVolumeAffected, !acceptedVolumeAffected {
                browser.status.stringValue = "Navigation stopped for volume operation."
                if let retained = location {
                    watch(retained)
                    browser.resumeAcceptedCommitPresentation()
                }
                // Keep stopped: Git and action recovery wait for normal navigation or refresh.
            }
        }
    }
    func volumeRemoved(_ url: URL) {
        if route.scopedTag != nil { releaseVolume(url) }
        else if location?.isWithin(url) == true || pendingFolder?.isWithin(url) == true || pendingListingRequest?.destination.isWithin(url) == true { navigate(FileManager.default.homeDirectoryForCurrentUser) }
    }
    func focusSearch() { guard location != nil else { return }; view.window?.makeFirstResponder(search); activate?() }
    func controlTextDidBeginEditing(_ notification: Notification) { activate?() }
    func controlTextDidChange(_ notification: Notification) {
        if location != nil, notification.object as AnyObject? === search { activate?(); options.query = search.stringValue; refresh() }
    }
    @objc func refresh() { navigate(route, refresh: true) }

    func refreshAfterDetailsTagRemoval() -> @MainActor () -> Bool {
        guard let folder = location else { return { false } }
        refresh()
        let listing = generation
        let navigation = navigationIdentity
        browser.preserveDetailsTagSelectionPresentation(for: listing)
        return { [weak self] in
            guard let self else { return false }
            return self.navigationIdentity == navigation && self.canActivateDetailsTag(folder: folder, listing: listing)
        }
    }
    @objc func goBack() { guard history.canGoBack else { return }; activate?(); var next = history; next.goBack(); navigate(next.location, proposedHistory: next) }
    @objc func goForward() { guard history.canGoForward else { return }; activate?(); var next = history; next.goForward(); navigate(next.location, proposedHistory: next) }
    @objc func goUp() { activate?(); if let location, location.path != "/" { navigate(location.deletingLastPathComponent()) } }
    func editAddress() { activate?(); address.edit(nil) }
    @objc private func changeLayout() {
        guard location != nil else { return }
        activate?()
        if let raw = layouts.selectedItem?.representedObject as? String, let mode = FileBrowser.ViewMode(rawValue: raw) { browser.viewMode = mode; changed?() }
    }
    @objc private func chooseFolder() {
        guard let window = view.window else { return }
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.directoryURL = location
        panel.beginSheetModal(for: window) { [weak self] response in if response == .OK, let url = panel.url { self?.activate?(); self?.navigate(url) } }
    }
    private func transferIn(_ mode: TransferMode) { guard route.scopedTag == nil, !stopped else { return }; activate?(); if let location, let urls = primarySelection?(), !urls.isEmpty { transfer?(urls, location, mode) } }
    private func transferOut(_ mode: TransferMode) { guard route.scopedTag == nil, !stopped else { return }; activate?(); if let destination = primaryLocation?(), !selected.isEmpty { transfer?(selected, destination, mode) } }
    @objc private func copyHere() { transferIn(.copy) }
    @objc private func moveHere() { transferIn(.move) }
    @objc private func copyToMain() { transferOut(.copy) }
    @objc private func moveToMain() { transferOut(.move) }
}
