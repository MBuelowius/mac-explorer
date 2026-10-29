import AppKit
import ExplorerCore
import Darwin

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
    let browser = FileBrowser()
    var options = BrowseOptions()
    var tagSelectionActive = false
    var restoreGrouping: ((URL) -> Void)?
    let address = AddressBar()
    private let search = PaneSearchField()
    private let layouts = NSPopUpButton()
    private let reader = DirectoryReader()
    private(set) var task: Task<Void, Never>?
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
    private var history = NavigationHistory()
    private var hasLocation = false
    var location: URL? { history.current }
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

    override func loadView() {
        view = NSView()
        address.setNavigationTarget(self, back: #selector(goBack), forward: #selector(goForward), up: #selector(goUp), refresh: #selector(refresh), homeFolder: true)
        address.navigate = { [weak self] url in self?.activate?(); self?.navigate(url) }
        address.jumpHistory = { [weak self] snapshot, direction, distance in
            guard let self, self.history == snapshot else { return }
            var proposed = snapshot
            guard proposed.go(direction, distance: distance), let url = proposed.current else { return }
            self.activate?()
            self.navigate(url, proposedHistory: proposed)
        }
        address.invalid = { [weak self] error in self?.reportError?(error) }
        address.search = { [weak self] query in
            guard let self else { return }
            self.activate?()
            self.options.query = query
            self.search.stringValue = query
            self.navigate(self.location ?? FileManager.default.homeDirectoryForCurrentUser, refresh: true)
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
        browser.open = { [weak self] entry in
            self?.activate?()
            if entry.canBrowse { self?.navigate(entry.url) } else { self?.openFile?(entry) }
        }
        browser.selectionChanged = { [weak self] entries in
            guard let self else { return }
            if let responder = self.view.window?.firstResponder as? NSView, responder.isDescendant(of: self.browser.view) { self.activate?() }
            self.selectionChanged?(entries)
        }
        browser.sortChanged = { [weak self] field, ascending in self?.options.sort = field; self?.options.ascending = ascending; self?.refresh() }
        browser.table.rename = { [weak self] in self?.activate?(); self?.rename?() }
        browser.table.preview = { [weak self] in self?.activate?(); self?.preview?() }
        browser.collection.rename = browser.table.rename; browser.collection.preview = browser.table.preview
        browser.receiveDrop = { [weak self] urls, target, flags, mask in
            guard let self, let location = target ?? self.location else { return false }
            return self.receiveDrop?(urls, location, flags, mask) ?? false
        }
        browser.springOpen = { [weak self] in self?.navigate($0) }
        let copyIn = NSButton(title: "Copy Here", target: self, action: #selector(copyHere))
        copyIn.toolTip = "Copy the selection from the main pane into this folder"
        let moveIn = NSButton(title: "Move Here", target: self, action: #selector(moveHere))
        moveIn.toolTip = "Move the selection from the main pane into this folder"
        let copyOut = NSButton(title: "Copy to Main", target: self, action: #selector(copyToMain))
        let moveOut = NSButton(title: "Move to Main", target: self, action: #selector(moveToMain))
        let actions = NSStackView(views: [copyIn, moveIn, copyOut, moveOut]); actions.spacing = 6
        for child in [navigation, tools, browser.view, actions] { child.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(child) }
        NSLayoutConstraint.activate([
            navigation.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 8), navigation.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8), navigation.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            tools.topAnchor.constraint(equalTo: navigation.bottomAnchor, constant: 8), tools.leadingAnchor.constraint(equalTo: navigation.leadingAnchor), tools.trailingAnchor.constraint(equalTo: navigation.trailingAnchor),
            browser.view.topAnchor.constraint(equalTo: tools.bottomAnchor, constant: 8), browser.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), browser.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            actions.topAnchor.constraint(equalTo: browser.view.bottomAnchor, constant: 6), actions.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8), actions.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -8), actions.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8)
        ])
    }

    func navigate(_ url: URL, proposedHistory: NavigationHistory? = nil, refresh: Bool = false) {
        loadViewIfNeeded()
        let token = beginListingRequest(for: url)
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
        task = Task { [weak self, reader] in
            do {
                try await reader.read(url, options: requested) { snapshot in
                    await MainActor.run {
                        guard let self, self.generation == token else { return }
                        if self.location?.standardizedFileURL != url.standardizedFileURL { self.restoreGrouping?(url) }
                        if !self.hasLocation {
                            self.history = NavigationHistory(initialLocation: .folder(url))
                            self.hasLocation = true
                        } else if let proposedHistory { self.history = proposedHistory }
                        else { self.history.visit(url) }
                        self.options = requested
                        self.search.stringValue = requested.query
                        if !refresh { self.tagSelectionActive = false }
                        self.address.current = url
                        self.address.finish()
                        if snapshot.finished { self.adaptLayout?(snapshot.entries, url) }
                        self.browser.display(snapshot.entries, message: snapshot.entries.isEmpty && snapshot.finished ? "No items in this view" : "", directory: url)
                        FolderAppearance.apply(to: self.browser, folder: url)
                        self.browser.status.stringValue = "\(snapshot.entries.count) \(snapshot.entries.count == 1 ? "item" : "items")" + (snapshot.skipped > 0 ? " · \(snapshot.skipped) unavailable" : "")
                        self.address.updateNavigation(self.history)
                        if snapshot.finished { self.watch(url); self.changed?() }
                    }
                }
            } catch is CancellationError { return }
            catch {
                guard let self, self.generation == token else { return }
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
        if watcherLocation != url.standardizedFileURL {
            watcherGeneration = UUID()
            watcherLocation = nil
            watcher?.cancel()
            watcher = nil
        }
        task?.cancel()
        generation = UUID()
        return generation
    }

    func stop() { task?.cancel(); generation = UUID(); watcherGeneration = UUID(); watcherLocation = nil; watcher?.cancel(); watcher = nil; address.cancelPendingWork() }
    func releaseVolume(_ url: URL) { if location?.isWithin(url) == true { stop() } }
    func volumeRemoved(_ url: URL) { if location?.isWithin(url) == true { navigate(FileManager.default.homeDirectoryForCurrentUser) } }
    func focusSearch() { view.window?.makeFirstResponder(search); activate?() }
    func controlTextDidBeginEditing(_ notification: Notification) { activate?() }
    func controlTextDidChange(_ notification: Notification) {
        if notification.object as AnyObject? === search { activate?(); options.query = search.stringValue; refresh() }
    }
    @objc func refresh() { if let location { navigate(location, refresh: true) } }
    @objc func goBack() { activate?(); var next = history; next.goBack(); if let url = next.current { navigate(url, proposedHistory: next) } }
    @objc func goForward() { activate?(); var next = history; next.goForward(); if let url = next.current { navigate(url, proposedHistory: next) } }
    @objc func goUp() { activate?(); if let location, location.path != "/" { navigate(location.deletingLastPathComponent()) } }
    func editAddress() { activate?(); address.edit(nil) }
    @objc private func changeLayout() {
        activate?()
        if let raw = layouts.selectedItem?.representedObject as? String, let mode = FileBrowser.ViewMode(rawValue: raw) { browser.viewMode = mode; changed?() }
    }
    @objc private func chooseFolder() {
        guard let window = view.window else { return }
        let panel = NSOpenPanel(); panel.canChooseFiles = false; panel.canChooseDirectories = true; panel.directoryURL = location
        panel.beginSheetModal(for: window) { [weak self] response in if response == .OK, let url = panel.url { self?.activate?(); self?.navigate(url) } }
    }
    private func transferIn(_ mode: TransferMode) { if let location, let urls = primarySelection?(), !urls.isEmpty { transfer?(urls, location, mode) } }
    private func transferOut(_ mode: TransferMode) { if let destination = primaryLocation?(), !selected.isEmpty { transfer?(selected, destination, mode) } }
    @objc private func copyHere() { transferIn(.copy) }
    @objc private func moveHere() { transferIn(.move) }
    @objc private func copyToMain() { transferOut(.copy) }
    @objc private func moveToMain() { transferOut(.move) }
}
