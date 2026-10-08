import AppKit
import ExplorerCore
import QuickLookUI
import Darwin

@MainActor
final class ExplorerWindow: NSWindowController, NSWindowDelegate, NSToolbarDelegate,
    NSSearchFieldDelegate, NSMenuItemValidation, NSToolbarItemValidation,
    @preconcurrency QLPreviewPanelDataSource, QLPreviewPanelDelegate {
    let address = AddressBar(frame: .zero)
    let browser = FileBrowser()
    let sidebar = FolderTree()
    let inspector = FileInspector()
    let splits = NSSplitViewController()
    let headerTabs = HeaderTabs(frame: NSRect(x: 0, y: 0, width: 1280, height: 40))
    var inspectorItem: NSSplitViewItem!
    var search: NSSearchToolbarItem!
    var history = NavigationHistory()
    var group = UUID()
    let id = UUID()
    var options = BrowseOptions()
    private let reader = DirectoryReader()
    private var listingTask: Task<Void, Never>?
    private var searchTask: Task<Void, Never>?
    private var generation = UUID()
    private var watcher: (any DispatchSourceFileSystemObject)?
    private let gitReader = GitRepository()
    private var gitTask: Task<Void, Never>?
    private var gitTimer: Timer?
    private var selectAfterListing: [URL] = []
    private var gitSnapshot: GitSnapshot?
    private var quickLookURLs: [URL] = []
    private var skipped = 0
    private var loading = false
    private var pendingLocation: URL?
    var application: ExplorerApp { NSApp.delegate as! ExplorerApp }
    var saved: SavedTab { SavedTab(path: (history.current ?? pendingLocation)?.path, options: options, icons: browser.icons, group: group) }

    init(saved: SavedTab? = nil) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 760),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: window)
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
        let content = NSSplitViewItem(viewController: browser)
        content.minimumThickness = 400
        splits.addSplitViewItem(content)
        inspectorItem = NSSplitViewItem(inspectorWithViewController: inspector)
        inspectorItem.minimumThickness = 250
        inspectorItem.maximumThickness = 340
        inspectorItem.canCollapse = true
        inspectorItem.isCollapsed = true
        splits.addSplitViewItem(inspectorItem)
        window.contentViewController = splits
        let toolbar = NSToolbar(identifier: "ExplorerNavigation")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.sizeMode = .small
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .bottom
        accessory.automaticallyAdjustsSize = false
        accessory.view = makeAddressRow()
        window.addTitlebarAccessoryViewController(accessory)
        let header = NSTitlebarAccessoryViewController()
        header.layoutAttribute = .top
        header.view = headerTabs
        window.addTitlebarAccessoryViewController(header)
        window.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(updateChromeAlignment(_:)), name: NSSplitView.didResizeSubviewsNotification, object: splits.splitView)
        window.center()
        address.navigate = { [weak self] in self?.navigate($0) }
        address.invalid = { [weak self] in self?.showError($0) }
        sidebar.navigate = { [weak self] url in if let url { self?.navigate(url) } else { self?.showHome() } }
        browser.open = { [weak self] in self?.open($0) }
        browser.home.navigate = { [weak self] in self?.navigate($0) }
        browser.selectionChanged = { [weak self] selected in self?.inspector.update(selected, git: self?.gitSnapshot); self?.updateStatus(); self?.validateCommands() }
        browser.sortChanged = { [weak self] field, ascending in
            self?.options.sort = field
            self?.options.ascending = ascending
            self?.refresh(nil)
        }
        browser.table.rename = { [weak self] in self?.renameItem(nil) }
        browser.table.preview = { [weak self] in self?.quickLook(nil) }
        browser.collection.rename = { [weak self] in self?.renameItem(nil) }
        browser.collection.preview = { [weak self] in self?.quickLook(nil) }
        browser.receiveDrop = { [weak self] urls, target, modifiers, mask in
            guard let self, let destination = target ?? self.history.current else { return false }
            return self.application.dropFiles(urls, into: self, folder: destination, modifiers: modifiers, sourceMask: mask)
        }
        browser.springOpen = { [weak self] url in self?.navigate(url) }
        sidebar.receiveDrop = { [weak self] urls, folder, modifiers, mask in
            guard let self else { return false }
            return self.application.dropFiles(urls, into: self, folder: folder, modifiers: modifiers, sourceMask: mask)
        }
        if let saved { options = saved.options; browser.icons = saved.icons }
        browser.table.rowHeight = UserDefaults.standard.bool(forKey: "compactRows") ? 23 : 30
        if let path = saved?.path { pendingLocation = URL(fileURLWithPath: path); navigate(pendingLocation!, refresh: true) }
        else { showHome() }
    }

    required init?(coder: NSCoder) { fatalError("Programmatic window") }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("sidebar"), .init("new"), .init("view"), .init("more"), .flexibleSpace, .init("search")]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(toolbar) }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if id.rawValue == "sidebar" {
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Sidebar"
            item.toolTip = "Show or hide the sidebar"
            item.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: "Toggle sidebar")
            item.target = self
            item.action = #selector(toggleSidebar(_:))
            return item
        }
        if ["new", "view", "more"].contains(id.rawValue) {
            let definitions = ["new": ("New", "plus"), "view": ("View", "list.bullet"), "more": ("Actions", "ellipsis")]
            let definition = definitions[id.rawValue]!
            let item = NSMenuToolbarItem(itemIdentifier: id)
            item.isBordered = true
            item.label = definition.0
            item.toolTip = definition.0
            item.image = NSImage(systemSymbolName: definition.1, accessibilityDescription: definition.0)
            item.menu = makeMenu(id.rawValue)
            item.visibilityPriority = .high
            return item
        }
        if id.rawValue == "search" {
            search = NSSearchToolbarItem(itemIdentifier: id)
            search.preferredWidthForSearchField = 220
            search.searchField.placeholderString = "Search this folder"
            search.searchField.delegate = self
            search.searchField.sendsSearchStringImmediately = true
            search.searchField.setAccessibilityLabel("Search within the current folder")
            search.searchField.widthAnchor.constraint(lessThanOrEqualToConstant: 220).isActive = true
            search.visibilityPriority = .low
            return search
        }
        return nil
    }

    private func makeAddressRow() -> NSView {
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 40))
        address.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(address)
        NSLayoutConstraint.activate([
            address.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 8),
            address.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -8),
            address.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])
        return content
    }

    @objc private func updateChromeAlignment(_ notification: Notification? = nil) {
        let collapsed = splits.splitViewItems[0].isCollapsed
        let width = collapsed ? 0 : sidebar.view.frame.width
        if abs(headerTabs.sidebarWidth - width) > 0.5 { headerTabs.sidebarWidth = width }
    }

    private func makeMenu(_ identifier: String) -> NSMenu {
        let menu = NSMenu()
        if identifier == "new" {
            return newItemsMenu()
        } else if identifier == "view" {
            for (title, action) in [("Details", #selector(showDetails(_:))), ("Icons", #selector(showIcons(_:)))] {
                menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
            }
            menu.addItem(.separator())
            let sort = NSMenuItem(title: "Sort By", action: nil, keyEquivalent: "")
            sort.submenu = makeMenu("sort")
            menu.addItem(sort)
            menu.addItem(.separator())
            for (title, action) in [("Show Details Pane", #selector(toggleInspector(_:))), ("Show Sidebar", #selector(toggleSidebar(_:))),
                ("Compact Rows", #selector(toggleCompact(_:))), ("Show Hidden Files", #selector(toggleHidden(_:))),
                ("Show File Extensions", #selector(toggleExtensions(_:)))] {
                menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
            }
        } else if identifier == "sort" {
            for (index, name) in ["Name", "Date Modified", "Kind", "Size"].enumerated() {
                let item = menu.addItem(withTitle: name, action: #selector(changeSort(_:)), keyEquivalent: "")
                item.tag = index
                item.target = self
            }
            menu.addItem(.separator())
            menu.addItem(withTitle: "Descending", action: #selector(toggleDescending(_:)), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Folders First", action: #selector(toggleFoldersFirst(_:)), keyEquivalent: "").target = self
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

    func navigate(_ url: URL, proposedHistory: NavigationHistory? = nil, refresh: Bool = false) {
        listingTask?.cancel()
        generation = UUID()
        let token = generation
        var requestedOptions = options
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
        listingTask = Task { [weak self, reader] in
            do {
                try await reader.read(url, options: requested) { snapshot in
                    await MainActor.run {
                        guard let self, self.generation == token else { return }
                        if self.history.current != url.standardizedFileURL || !refresh {
                            if let proposedHistory { self.history = proposedHistory }
                            else { self.history.visit(url) }
                            self.options = requested
                            self.gitTask?.cancel()
                            self.gitSnapshot = nil
                            self.address.updateGit(nil)
                            self.browser.updateGit(nil)
                            self.pendingLocation = nil
                            self.application.recordLocation(url)
                            self.search.searchField.stringValue = requested.query
                            self.address.current = url
                            self.sidebar.select(url)
                            self.address.finish()
                            self.window?.title = self.application.locationTitle(for: url)
                            self.application.refreshTabHeaders()
                            self.search.searchField.placeholderString = "Search this folder"
                            self.search.searchField.toolTip = "Search in \(url.path)"
                            self.search.searchField.isEnabled = true
                            self.installWatcher(url)
                            self.startGitUpdates()
                        }
                        self.skipped = snapshot.skipped
                        self.loading = !snapshot.finished
                        let text = snapshot.entries.isEmpty && snapshot.finished ? (requested.query.isEmpty && requested.kind == .all && requested.modifiedWithinDays == nil && requested.tag == nil ? "This folder is empty.\nUse New to create a file or folder." : "No matches in this folder.\nClear or change your search filters.") : ""
                        self.browser.display(snapshot.entries, message: text)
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
            } catch is CancellationError { return }
            catch {
                guard let self, self.generation == token else { return }
                self.loading = false
                self.browser.status.stringValue = "Cannot open \(url.path): \(error.localizedDescription)"
                if self.history.current == nil { self.browser.message.stringValue = "Cannot open this location.\nChoose Open Folder to select an accessible folder."; self.browser.message.isHidden = false }
                self.showError(error)
            }
        }
    }

    func showHome(proposedHistory: NavigationHistory? = nil) {
        listingTask?.cancel()
        searchTask?.cancel()
        generation = UUID()
        watcher?.cancel()
        watcher = nil
        gitTask?.cancel()
        gitTimer?.invalidate()
        gitSnapshot = nil
        address.updateGit(nil)
        browser.updateGit(nil)
        if let proposedHistory { history = proposedHistory } else { history.visitHome() }
        pendingLocation = nil
        options.query = ""
        loading = false
        window?.title = "Home"
        application.refreshTabHeaders()
        address.current = nil
        address.finish()
        address.updateNavigation(history)
        search.searchField.stringValue = ""
        search.searchField.isEnabled = false
        sidebar.select(nil)
        browser.displayHome(application: application)
        browser.status.stringValue = "Home · \(application.cloudDrives.count) cloud locations · \(application.volumes.count) mounted drives"
        validateCommands()
        application.saveSession()
    }

    func locationsChanged() {
        sidebar.favorites = application.favorites
        sidebar.cloudDrives = application.cloudDrives
        sidebar.volumes = application.volumes
        sidebar.ejecting = application.ejecting
        sidebar.reload()
        sidebar.select(history.current)
        if history.current == nil {
            browser.displayHome(application: application)
            browser.status.stringValue = "Home · \(application.cloudDrives.count) cloud locations · \(application.volumes.count) mounted drives"
        }
    }

    func releaseVolume(_ url: URL) {
        if history.current?.isWithin(url) == true || pendingLocation?.isWithin(url) == true {
            listingTask?.cancel()
            searchTask?.cancel()
            generation = UUID()
            watcher?.cancel()
            watcher = nil
            gitTask?.cancel()
            gitTimer?.invalidate()
        }
        if quickLookURLs.contains(where: { $0.isWithin(url) }) {
            QLPreviewPanel.shared()?.orderOut(nil)
            quickLookURLs = []
        }
    }

    func volumeRemoved(_ url: URL) {
        if history.current?.isWithin(url) == true || pendingLocation?.isWithin(url) == true { showHome() }
    }

    func resumeVolume(_ url: URL) {
        if let current = history.current, current.isWithin(url) { installWatcher(current); startGitUpdates(); refresh(nil) }
    }

    private func installWatcher(_ url: URL) {
        watcher?.cancel()
        let descriptor = Darwin.open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .delete, .rename, .revoke], queue: .main)
        source.setEventHandler { [weak self] in Task { @MainActor in
            guard let self, !self.loading else { return }
            self.refresh(nil)
        } }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        watcher = source
    }

    func updateStatus() {
        guard history.current != nil else { return }
        let selected = browser.selected
        let size = selected.filter { !$0.isDirectory }.reduce(Int64(0)) { $0 + $1.size }
        browser.status.stringValue = "\(browser.entries.count) \(options.query.isEmpty ? "items" : "matches")" +
            (loading ? " · loading" : "") + (selected.isEmpty ? "" : " · \(selected.count) selected · \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))") +
            (options.query.isEmpty ? "" : " · \(options.recursive ? "including subfolders" : "current folder only")") + (options.tag.map { " · Tag: \($0)" } ?? "") + (skipped == 0 ? "" : " · \(skipped) unavailable items")
        browser.table.setAccessibilityLabel("Files in \(history.current!.path)")
    }

    func controlTextDidChange(_ notification: Notification) {
        options.query = search.searchField.stringValue
        searchTask?.cancel()
        searchTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(180)); self?.refresh(nil) }
            catch is CancellationError { return }
            catch { self?.showError(error) }
        }
    }

    @objc func editAddress(_ sender: Any?) { address.edit(sender) }
    @objc func focusSearch(_ sender: Any?) { if history.current != nil { search.beginSearchInteraction() } }
    @objc func refresh(_ sender: Any?) { if let url = history.current { navigate(url, refresh: true) } else { showHome() } }
    @objc func goBack(_ sender: Any?) {
        guard history.canGoBack else { return }
        var next = history; next.goBack()
        if let url = next.current { navigate(url, proposedHistory: next) } else { showHome(proposedHistory: next) }
    }
    @objc func goForward(_ sender: Any?) {
        guard history.canGoForward else { return }
        var next = history; next.goForward()
        if let url = next.current { navigate(url, proposedHistory: next) } else { showHome(proposedHistory: next) }
    }
    @objc func goUp(_ sender: Any?) { if let current = history.current, current.path != "/" { navigate(current.deletingLastPathComponent()) } }
    @objc func goHome(_ sender: Any?) { showHome() }
    @objc func toggleInspector(_ sender: Any?) { inspectorItem.isCollapsed.toggle(); validateCommands() }
    @objc func toggleSidebar(_ sender: Any?) { splits.splitViewItems[0].isCollapsed.toggle(); updateChromeAlignment() }
    @objc func showDetails(_ sender: Any?) { browser.icons = false; validateCommands(); application.saveSession() }
    @objc func showIcons(_ sender: Any?) { browser.icons = true; validateCommands(); application.saveSession() }
    @objc func toggleHidden(_ sender: Any?) { options.showHidden.toggle(); refresh(nil) }
    @objc func toggleFoldersFirst(_ sender: Any?) { options.foldersFirst.toggle(); refresh(nil) }
    @objc func toggleDescending(_ sender: Any?) { options.ascending.toggle(); refresh(nil) }
    @objc func toggleCompact(_ sender: Any?) { let compact = browser.table.rowHeight != 23; browser.table.rowHeight = compact ? 23 : 30; UserDefaults.standard.set(compact, forKey: "compactRows") }
    @objc func toggleExtensions(_ sender: Any?) {
        UserDefaults.standard.set(!UserDefaults.standard.bool(forKey: "hideExtensions"), forKey: "hideExtensions")
        for controller in application.controllers { controller.browser.refreshLabels(application: application) }
    }
    @objc func changeSort(_ sender: NSMenuItem) { options.sort = SortField.allCases[sender.tag]; refresh(nil) }
    @objc func toggleRecursive(_ sender: Any?) { options.recursive.toggle(); refresh(nil) }
    @objc func changeKind(_ sender: NSMenuItem) { options.kind = KindFilter.allCases[sender.tag]; refresh(nil) }
    @objc func changeDateFilter(_ sender: NSMenuItem) { options.modifiedWithinDays = sender.tag == 0 ? nil : sender.tag; refresh(nil) }
    @objc func pinFolder(_ sender: Any?) { if let current = history.current { application.pin(current) } }
    @objc func unpinFolder(_ sender: Any?) { if let current = history.current { application.unpin(current) } }
    @objc func showPackageContents(_ sender: Any?) { if let entry = browser.selected.first, entry.isPackage { navigate(entry.url) } }

    @objc func openFolder(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Open Folder"
        panel.beginSheetModal(for: window!) { [weak self] response in
            if response == .OK, let url = panel.url { self?.navigate(url) }
        }
    }
    func open(_ entry: FileEntry) {
        if entry.canBrowse { navigate(entry.url) }
        else if NSWorkspace.shared.open(entry.url) { application.recordRecent(entry.url) }
        else { showError(NSError(domain: "MacExplorer", code: 1, userInfo: [NSLocalizedDescriptionKey: "No application could open \(entry.name). Use Open With to choose one."])) }
    }
    @objc func openSelection(_ sender: Any?) { browser.selected.forEach { open($0) } }
    @objc func revealInFinder(_ sender: Any?) { NSWorkspace.shared.activateFileViewerSelecting(browser.selected.map(\.url)) }
    @objc func copyPath(_ sender: Any?) {
        let paths = browser.selected.isEmpty ? [history.current?.path].compactMap { $0 } : browser.selected.map { $0.url.path }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(paths.joined(separator: "\n"), forType: .string)
    }
    @objc func openTerminal(_ sender: Any?) {
        openTerminalApplication(application.terminalURL)
    }
    @objc func shareItems(_ sender: Any?) {
        guard !browser.selected.isEmpty else { return }
        NSSharingServicePicker(items: browser.selected.map(\.url)).show(relativeTo: browser.view.bounds, of: browser.view, preferredEdge: .minY)
    }

    func promptName(_ title: String, initial: String, submit: @escaping (String) -> Void) {
        let alert = NSAlert()
        alert.messageText = title
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Cancel")
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 320, height: 24)
        field.setAccessibilityLabel("Name")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window!) { response in if response == .alertFirstButtonReturn { submit(field.stringValue) } }
        field.selectText(nil)
    }

    @objc func newFile(_ sender: Any?) {
        let template = (sender as? NSMenuItem)?.representedObject as? FileTemplate ?? .text
        guard let current = history.current, !application.isOperating else { return }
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
        gitTask = Task { [weak self, gitReader] in
            defer { self?.gitTask = nil }
            do {
                let snapshot = try await gitReader.inspect(folder)
                guard !Task.isCancelled, let self, self.history.current == folder else { return }
                self.gitSnapshot = snapshot
                self.address.updateGit(snapshot)
                self.browser.updateGit(snapshot)
                self.inspector.update(self.browser.selected, git: snapshot)
            } catch {
                if !Task.isCancelled, let self, self.history.current == folder { self.address.updateGit(nil, error: error.localizedDescription) }
            }
        }
    }
    @objc func newFolder(_ sender: Any?) {
        guard let current = history.current, !application.isOperating else { return }
        promptName("New Folder", initial: "Untitled Folder") { [weak self] name in
            guard let self else { return }
            self.application.runOperation { [weak self, operations = self.application.operations] in
                let action = try await operations.createFolder(in: current, name: name)
                self?.application.undoStack.append([action])
            }
        }
    }
    @objc func renameItem(_ sender: Any?) {
        guard browser.selected.count == 1, !application.isOperating else { return }
        let item = browser.selected[0]
        promptName("Rename \(item.name)", initial: item.name) { [weak self] name in
            guard let self else { return }
            self.application.runOperation { [weak self, operations = self.application.operations] in
                let action = try await operations.rename(item.url, to: name)
                self?.application.undoStack.append([action])
            }
        }
    }
    @objc func copy(_ sender: Any?) {
        let urls = browser.selected.map(\.url)
        guard !urls.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(urls.map { $0 as NSURL })
        application.cutPasteboardChange = nil
        validateCommands()
    }
    @objc func cut(_ sender: Any?) { copy(sender); application.cutPasteboardChange = NSPasteboard.general.changeCount }
    @objc func paste(_ sender: Any?) { paste(move: application.cutPasteboardChange == NSPasteboard.general.changeCount) }
    @objc func movePastedItems(_ sender: Any?) { paste(move: true) }
    private func paste(move: Bool) {
        guard let current = history.current, let urls = NSPasteboard.general.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] else { return }
        transfer(urls, to: current, mode: move ? .move : .copy)
    }
    @objc func duplicateItems(_ sender: Any?) {
        guard let current = history.current else { return }
        transfer(browser.selected.map(\.url), to: current, mode: .copy, keepBoth: true)
    }

    func transfer(_ urls: [URL], to destination: URL, mode: TransferMode, keepBoth: Bool = false) {
        guard !urls.isEmpty, !application.isOperating else { return }
        let application = application
        application.runOperation { [weak self, operations = application.operations] in
            let result = try await operations.transfer(urls, to: destination, mode: mode, collision: { [weak self] source, target in
                if keepBoth { return .keepBoth }
                return await self?.resolveCollision(source, target) ?? .cancel
            }, progress: { record in await application.updateOperation(record) })
            if !result.undo.isEmpty { application.undoStack.append(result.undo) }
            if mode == .move { application.cutPasteboardChange = nil }
            application.updateOperation(result.record)
            if result.record.failed > 0 { application.showActivity(nil) }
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
        let urls = browser.selected.map(\.url)
        guard !urls.isEmpty, !application.isOperating else { return }
        let alert = NSAlert()
        alert.messageText = "Move \(urls.count) \(urls.count == 1 ? "item" : "items") to Trash?"
        alert.informativeText = urls.map(\.lastPathComponent).joined(separator: "\n")
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window!) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let application = self.application
            application.runOperation { [operations = application.operations] in
                let result = try await operations.trash(urls)
                if !result.undo.isEmpty { application.undoStack.append(result.undo) }
                application.updateOperation(result.record)
                if result.record.failed > 0 { application.showActivity(nil) }
            }
        }
    }
    @objc func undoOperation(_ sender: Any?) {
        guard let actions = application.undoStack.last, !application.isOperating else { return }
        let application = application
        application.runOperation { [operations = application.operations] in
            try await operations.undo(actions)
            application.undoStack.removeLast()
        }
    }
    @objc func showActivity(_ sender: Any?) { application.showActivity(sender) }
    @objc func quickLook(_ sender: Any?) {
        quickLookURLs = browser.selected.map(\.url)
        guard !quickLookURLs.isEmpty else { return }
        let panel = QLPreviewPanel.shared()!
        panel.dataSource = self
        panel.delegate = self
        panel.reloadData()
        panel.makeKeyAndOrderFront(nil)
    }
    override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }
    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { panel.dataSource = self; panel.delegate = self }
    }
    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { panel.dataSource = nil; panel.delegate = nil }
    }
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { quickLookURLs.count }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { quickLookURLs[index] as NSURL }

    func showError(_ error: Error) { NSAlert(error: error).beginSheetModal(for: window!) }
    func validateCommands() {
        window?.toolbar?.validateVisibleItems()
        if let view = window?.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == "view" }) {
            view.image = NSImage(systemSymbolName: browser.icons ? "square.grid.2x2" : "list.bullet", accessibilityDescription: "View")
        }
    }
    private func canPerform(_ action: Selector?) -> Bool {
        let selected = browser.selected
        let current = history.current
        let operating = application.isOperating || !application.ejecting.isEmpty
        switch action {
        case #selector(goBack(_:)): return history.canGoBack
        case #selector(goForward(_:)): return history.canGoForward
        case #selector(goUp(_:)): return current != nil && current!.path != "/"
        case #selector(focusSearch(_:)), #selector(pinFolder(_:)), #selector(refreshGit(_:)), #selector(filterTag(_:)): return current != nil
        case #selector(openTerminal(_:)), #selector(openInTerminalApp(_:)): return current != nil || !selected.isEmpty
        case #selector(showDetails(_:)), #selector(showIcons(_:)): return current != nil
        case #selector(unpinFolder(_:)): return current != nil && application.favorites.contains(current!)
        case #selector(renameItem(_:)): return selected.count == 1 && !operating
        case #selector(newFolder(_:)), #selector(newFile(_:)): return current != nil && !operating
        case #selector(editTags(_:)), #selector(toggleTag(_:)): return !selected.isEmpty && !operating
        case #selector(paste(_:)), #selector(movePastedItems(_:)): return current != nil && !operating && NSPasteboard.general.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
        case #selector(duplicateItems(_:)): return !selected.isEmpty && !operating && current != nil
        case #selector(trashItems(_:)), #selector(cut(_:)): return !selected.isEmpty && !operating
        case #selector(copy(_:)), #selector(shareItems(_:)), #selector(openSelection(_:)), #selector(openWith(_:)), #selector(revealInFinder(_:)), #selector(quickLook(_:)): return !selected.isEmpty
        case #selector(showPackageContents(_:)): return selected.count == 1 && selected[0].isPackage
        case #selector(undoOperation(_:)): return !application.undoStack.isEmpty && !operating
        default: return true
        }
    }
    func validateToolbarItem(_ item: NSToolbarItem) -> Bool { canPerform(item.action) }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(changeSort(_:)): item.state = SortField.allCases[item.tag] == options.sort ? .on : .off
        case #selector(toggleInspector(_:)): item.state = inspectorItem.isCollapsed ? .off : .on
        case #selector(toggleSidebar(_:)): item.state = splits.splitViewItems[0].isCollapsed ? .off : .on
        case #selector(toggleHidden(_:)): item.state = options.showHidden ? .on : .off
        case #selector(toggleFoldersFirst(_:)): item.state = options.foldersFirst ? .on : .off
        case #selector(toggleDescending(_:)): item.state = options.ascending ? .off : .on
        case #selector(toggleRecursive(_:)): item.state = options.recursive ? .on : .off
        case #selector(showDetails(_:)): item.state = browser.icons ? .off : .on
        case #selector(showIcons(_:)): item.state = browser.icons ? .on : .off
        case #selector(toggleCompact(_:)): item.state = browser.table.rowHeight == 23 ? .on : .off
        case #selector(toggleExtensions(_:)): item.state = UserDefaults.standard.bool(forKey: "hideExtensions") ? .off : .on
        case #selector(changeKind(_:)): item.state = KindFilter.allCases[item.tag] == options.kind ? .on : .off
        case #selector(changeDateFilter(_:)): item.state = (options.modifiedWithinDays ?? 0) == item.tag ? .on : .off
        case #selector(filterTag(_:)): item.state = options.tag == item.representedObject as? String ? .on : .off
        default: break
        }
        return canPerform(item.action)
    }
    func windowDidBecomeKey(_ notification: Notification) {
        application.hideOtherTabs(in: group, except: window!)
        validateCommands()
        application.refreshTabHeaders()
    }
    func windowDidResize(_ notification: Notification) {
        headerTabs.needsLayout = true
        updateChromeAlignment()
        validateCommands()
    }
    func windowWillClose(_ notification: Notification) { headerTabs.stopTracking(); listingTask?.cancel(); gitTask?.cancel(); gitTimer?.invalidate(); watcher?.cancel(); application.remove(self) }
}
