import AppKit
import ExplorerCore
import Darwin

@MainActor
final class ExplorerApp: NSObject, NSApplicationDelegate, NSMenuItemValidation, NSMenuDelegate {
    var controllers: [ExplorerWindow] = []
    var windowFactory: (SavedTab?) -> ExplorerWindow = { ExplorerWindow(saved: $0) }
    private(set) var selectedTabs: [UUID: UUID] = [:]
    private(set) var activeTabID: UUID?
    let operations: FileOperations
    var undoStack: [[UndoAction]] = []
    typealias FileUndoReporting = @Sendable ([UndoAction]) async -> FileUndoReport
    let reportFileUndo: FileUndoReporting
    private(set) var fileUndoReports: [FileUndoSessionReport] = []
    typealias TagPreparation = @Sendable ([URL], [URL], [URL]) async throws -> TagEditSession
    let prepareTagEdit: TagPreparation
    private(set) var quarantinedTagUndo: [UndoAction] = []
    private(set) var tagOutcomes: [OperationResult] = []
    private(set) var tagUndoOutcomes: [TagUndoResult] = []
    let cutClipboard: CutClipboard
    // Existing command-isolation assertions read this; the session owns all mutable Cut state.
    var cutPasteboardChange: Int? { cutClipboard.ownedChangeCount }
    private(set) var operationTask: Task<Void, Never>?
    var isOperating: Bool { operationTask != nil }
    private(set) var records: [OperationRecord] = []
    private(set) var activityPanel: ActivityPanel?
    private lazy var liveTransfer = TransferLiveActivity(showActivity: { [weak self] in self?.showActivity(nil) }, stop: { [weak self] in self?.cancelOperation(nil) })
    private var currentOperationID: UUID?
    private var isStoppingOperation = false
    private var settingsPanel: NSWindow?
    private var settingsController: ExplorerSettings?
    private var launching = true
    private var terminating = false
    private(set) var cloudDrives: [CloudDrive] = []
    private(set) var volumes: [MountedVolume] = []
    private(set) var cloudDiscoveryError: String?
    private(set) var ejecting: Set<URL> = []
    private var cloudWatcher: (any DispatchSourceFileSystemObject)?
    private var locationsTask: Task<Void, Never>?
    private var closedTabs: [SavedTab] = []
    private let navigationMenu = NSMenu(title: "Navigate")
    var favorites: [URL] {
        if let paths = UserDefaults.standard.stringArray(forKey: "favorites") { return paths.map { URL(fileURLWithPath: $0) } }
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [home] + ["Desktop", "Documents", "Downloads"].map { home.appendingPathComponent($0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }
    var recent: [URL] { (UserDefaults.standard.stringArray(forKey: "recent") ?? []).map { URL(fileURLWithPath: $0) } }
    var recentFolders: [URL] { (UserDefaults.standard.stringArray(forKey: "recentFolders") ?? []).map { URL(fileURLWithPath: $0) } }
    var knownTags: [FileTag] {
        let names = UserDefaults.standard.stringArray(forKey: "tagNames") ?? []
        let colors = UserDefaults.standard.dictionary(forKey: "tagColors") as? [String: Int] ?? [:]
        return FileTag.standard + names.filter { name in !FileTag.standard.contains { $0.name == name } }.map { FileTag($0, color: colors[$0] ?? 0) }
    }
    var terminalURL: URL { URL(fileURLWithPath: UserDefaults.standard.string(forKey: "terminalApp") ?? "/System/Applications/Utilities/Terminal.app") }
    var terminalName: String { FileManager.default.displayName(atPath: terminalURL.path).replacingOccurrences(of: ".app", with: "") }
    var terminalApps: [URL] {
        var apps = [URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app")]
        for id in ["com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty", "org.alacritty", "net.kovidgoyal.kitty", "co.zeit.hyper", "org.wezfurlong.wezterm"] {
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id), !apps.contains(url) { apps.append(url) }
        }
        if !apps.contains(terminalURL), FileManager.default.fileExists(atPath: terminalURL.path) { apps.append(terminalURL) }
        return apps
    }
    var active: ExplorerWindow? { controllers.first { $0.window === NSApp.keyWindow } ?? controllers.first { $0.window === NSApp.mainWindow } ?? controllers.first { $0.id == activeTabID } ?? controllers.first { $0.window?.isVisible == true } ?? controllers.last }

    func locationTitle(for url: URL) -> String {
        if let drive = cloudDrives.first(where: { $0.url.path == url.path }) { return drive.title }
        if url.path == FileManager.default.homeDirectoryForCurrentUser.path { return "Home Folder" }
        if let volume = volumes.first(where: { $0.url.path == url.path }) { return volume.title }
        return FileManager.default.displayName(atPath: url.path)
    }

    override convenience init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("MacExplorer")
        self.init(operations: FileOperations(journal: support.appendingPathComponent("operations.json")))
    }

    init(operations: FileOperations, pasteboard: NSPasteboard = .general, cutClipboard: CutClipboard? = nil,
         tagEngine: TagMutationEngine = .init(), prepareTagEdit: TagPreparation? = nil,
         reportFileUndo: FileUndoReporting? = nil) {
        self.reportFileUndo = reportFileUndo ?? { actions in await operations.undoReporting(actions) }
        self.prepareTagEdit = prepareTagEdit ?? { urls, roots, exclusions in
            let scope = try await tagEngine.captureScope(roots: roots, excludedRoots: exclusions)
            var snapshots: [FileTags.Snapshot] = []
            for url in urls {
                try Task.checkCancellation()
                snapshots.append(try await tagEngine.snapshot(url, in: scope))
            }
            return TagEditSession(scope: scope, snapshots: snapshots)
        }
        self.operations = operations
        self.cutClipboard = cutClipboard ?? CutClipboard(pasteboard: pasteboard)
        super.init()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        cutClipboard.reconcile()
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        ExplorerSettingsValues(defaults: .standard).applyAppearance()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"), let icon = NSImage(contentsOf: url) {
            NSApp.applicationIconImage = icon
        }
        refreshLocations()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(self, selector: #selector(volumeNotification(_:)), name: name, object: nil)
        }
        watchCloudLocations()
        installMenus()
        NSWindow.allowsAutomaticWindowTabbing = false
        let arguments = CommandLine.arguments
        if let index = arguments.firstIndex(of: "--folder"), arguments.indices.contains(index + 1) {
            addWindow(saved: SavedTab(path: arguments[index + 1], options: BrowseOptions(), icons: false), tab: false)
        } else if !UserDefaults.standard.bool(forKey: "disableRestore"),
                  let data = UserDefaults.standard.data(forKey: "tabs"),
                  let tabs = try? JSONDecoder().decode([SavedTab].self, from: data), !tabs.isEmpty {
            restoreSession(tabs)
        } else {
            let startup = UserDefaults.standard.string(forKey: "startupFolder")
            addWindow(saved: startup.map { SavedTab(path: $0, options: BrowseOptions(), icons: false) }, tab: false)
        }
        if active?.window?.isMiniaturized != true { NSApp.activate(ignoringOtherApps: true) }
        launching = false
        Task {
            do { records = try await operations.previousRecords(); updateActivity() }
            catch { active?.showError(error) }
        }
    }

    func installMenus() {
        let main = NSMenu()
        let app = NSMenu(title: "Mac Explorer")
        app.addItem(withTitle: "About Mac Explorer", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(withTitle: "Settings…", action: #selector(showSettings(_:)), keyEquivalent: ",").target = self
        app.addItem(.separator())
        let services = NSMenu(title: "Services")
        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        app.addItem(servicesItem)
        NSApp.servicesMenu = services
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Mac Explorer", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Mac Explorer", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        append(app, to: main)
        let file = NSMenu(title: "File")
        file.addItem(withTitle: "New Tab", action: #selector(newTab(_:)), keyEquivalent: "t").target = self
        file.addItem(withTitle: "New Window", action: #selector(newWindow(_:)), keyEquivalent: "n").target = self
        let newFile = file.addItem(withTitle: "New File…", action: #selector(ExplorerWindow.newFile(_:)), keyEquivalent: "n")
        newFile.keyEquivalentModifierMask = [.command, .option]
        let reopen = file.addItem(withTitle: "Reopen Closed Tab", action: #selector(reopenTab(_:)), keyEquivalent: "t")
        reopen.keyEquivalentModifierMask = [.command, .shift]
        reopen.target = self
        file.addItem(withTitle: "Open Folder…", action: #selector(ExplorerWindow.openFolder(_:)), keyEquivalent: "o")
        let newFolder = file.addItem(withTitle: "New Folder…", action: #selector(ExplorerWindow.newFolder(_:)), keyEquivalent: "n")
        newFolder.keyEquivalentModifierMask = [.command, .shift]
        file.addItem(withTitle: "Open Selection", action: #selector(ExplorerWindow.openSelection(_:)), keyEquivalent: "\u{f701}")
        file.addItem(withTitle: "Open With…", action: #selector(ExplorerWindow.openWith(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Tags…", action: #selector(ExplorerWindow.editTags(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Rename…", action: #selector(ExplorerWindow.renameItem(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Batch Rename…", action: #selector(ExplorerWindow.batchRenameItems(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Compress to ZIP", action: #selector(ExplorerWindow.compressItems(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Extract ZIP", action: #selector(ExplorerWindow.extractArchive(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Quick Look", action: #selector(ExplorerWindow.quickLook(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Get Info", action: #selector(ExplorerWindow.showProperties(_:)), keyEquivalent: "i")
        file.addItem(withTitle: "Calculate SHA-256…", action: #selector(ExplorerWindow.calculateChecksum(_:)), keyEquivalent: "")
        file.addItem(withTitle: "Move to Trash…", action: #selector(ExplorerWindow.trashItems(_:)), keyEquivalent: "\u{8}")
        file.addItem(.separator())
        file.addItem(withTitle: "Close Tab", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        append(file, to: main)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo File Operation", action: #selector(ExplorerWindow.undoOperation(_:)), keyEquivalent: "z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(ExplorerWindow.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(ExplorerWindow.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(ExplorerWindow.paste(_:)), keyEquivalent: "v")
        let move = edit.addItem(withTitle: "Move Copied Items Here", action: #selector(ExplorerWindow.movePastedItems(_:)), keyEquivalent: "v")
        move.keyEquivalentModifierMask = [.command, .option]
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Duplicate", action: #selector(ExplorerWindow.duplicateItems(_:)), keyEquivalent: "d")
        append(edit, to: main)
        let navigate = navigationMenu
        navigate.delegate = self
        navigate.addItem(withTitle: "Back", action: #selector(ExplorerWindow.goBack(_:)), keyEquivalent: "[")
        navigate.addItem(withTitle: "Forward", action: #selector(ExplorerWindow.goForward(_:)), keyEquivalent: "]")
        for title in ["Back History", "Forward History"] {
            let history = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            history.submenu = NSMenu(title: title)
            navigate.addItem(history)
        }
        navigate.addItem(withTitle: "Parent Folder", action: #selector(ExplorerWindow.goUp(_:)), keyEquivalent: "\u{f700}")
        navigate.addItem(withTitle: "Home", action: #selector(ExplorerWindow.goHome(_:)), keyEquivalent: "")
        navigate.addItem(withTitle: "Connect to Server…", action: #selector(ExplorerWindow.connectToServer(_:)), keyEquivalent: "k")
        navigate.addItem(withTitle: "Edit Address", action: #selector(ExplorerWindow.editAddress(_:)), keyEquivalent: "l")
        navigate.addItem(withTitle: "Refresh", action: #selector(ExplorerWindow.refreshActivePane(_:)), keyEquivalent: "r")
        append(navigate, to: main)
        let view = NSMenu(title: "View")
        view.addItem(withTitle: "Details", action: #selector(ExplorerWindow.showDetails(_:)), keyEquivalent: "1")
        view.addItem(withTitle: "Icons", action: #selector(ExplorerWindow.showIcons(_:)), keyEquivalent: "2")
        for (title, raw, key) in [("Columns", "columns", "3"), ("Gallery", "gallery", "4"), ("List", "list", "5"), ("Cards", "tiles", "6")] {
            view.addItem(withTitle: title, action: #selector(ExplorerWindow.chooseLayout(_:)), keyEquivalent: key).representedObject = raw
        }
        view.addItem(withTitle: "Choose Layout…", action: #selector(ExplorerWindow.showLayoutPicker(_:)), keyEquivalent: "")
        let grouping = fileGroupingMenu(target: nil)
        let groupingItem = NSMenuItem(title: "Group By", action: nil, keyEquivalent: "")
        groupingItem.submenu = grouping
        view.addItem(groupingItem)
        view.addItem(withTitle: "Dual Pane", action: #selector(ExplorerWindow.toggleDualPane(_:)), keyEquivalent: "\\").keyEquivalentModifierMask = [.command, .shift]
        view.addItem(withTitle: "Show Hidden Files", action: #selector(ExplorerWindow.toggleHidden(_:)), keyEquivalent: ".").keyEquivalentModifierMask = [.command, .shift]
        view.addItem(withTitle: "Toggle Details Pane", action: #selector(ExplorerWindow.toggleInspector(_:)), keyEquivalent: "")
        view.addItem(withTitle: "Preview Pane", action: #selector(ExplorerWindow.togglePreviewPane(_:)), keyEquivalent: "p").keyEquivalentModifierMask = [.command, .option]
        view.addItem(withTitle: "Arrange Panes Side by Side", action: #selector(ExplorerWindow.arrangePanesVertically(_:)), keyEquivalent: "")
        view.addItem(withTitle: "Arrange Panes Top and Bottom", action: #selector(ExplorerWindow.arrangePanesHorizontally(_:)), keyEquivalent: "")
        view.addItem(withTitle: "Swap Panes", action: #selector(ExplorerWindow.swapPanes(_:)), keyEquivalent: "")
        view.addItem(withTitle: "Show Sidebar", action: #selector(ExplorerWindow.toggleSidebar(_:)), keyEquivalent: "")
        view.addItem(withTitle: "Activity", action: #selector(showActivity(_:)), keyEquivalent: "").target = self
        view.addItem(withTitle: "Command Palette…", action: #selector(ExplorerWindow.showCommandPalette(_:)), keyEquivalent: "p").keyEquivalentModifierMask = [.command, .shift]
        view.addItem(withTitle: "Customize Toolbar…", action: #selector(ExplorerWindow.customizeToolbar(_:)), keyEquivalent: "")
        append(view, to: main)
        let search = NSMenu(title: "Search")
        search.addItem(withTitle: "Search Current Folder", action: #selector(ExplorerWindow.focusSearch(_:)), keyEquivalent: "f")
        search.addItem(withTitle: "Include Subfolders", action: #selector(ExplorerWindow.toggleRecursive(_:)), keyEquivalent: "")
        let kinds = NSMenu(title: "Kind")
        for (index, kind) in KindFilter.allCases.enumerated() { kinds.addItem(withTitle: kind.rawValue, action: #selector(ExplorerWindow.changeKind(_:)), keyEquivalent: "").tag = index }
        let kindItem = NSMenuItem(title: "Kind", action: nil, keyEquivalent: "")
        kindItem.submenu = kinds
        search.addItem(kindItem)
        let dates = NSMenu(title: "Modified")
        for (title, days) in [("Any Time", 0), ("Last 24 Hours", 1), ("Last 7 Days", 7), ("Last 30 Days", 30)] {
            dates.addItem(withTitle: title, action: #selector(ExplorerWindow.changeDateFilter(_:)), keyEquivalent: "").tag = days
        }
        let dateItem = NSMenuItem(title: "Modified", action: nil, keyEquivalent: "")
        dateItem.submenu = dates
        search.addItem(dateItem)
        let tags = NSMenu(title: "Tags")
        tags.addItem(withTitle: "All Tags", action: #selector(ExplorerWindow.filterTag(_:)), keyEquivalent: "")
        for tag in knownTags {
            tags.addItem(withTitle: tag.name, action: #selector(ExplorerWindow.filterTag(_:)), keyEquivalent: "").representedObject = tag.name
        }
        let tagItem = NSMenuItem(title: "Tags", action: nil, keyEquivalent: "")
        tagItem.submenu = tags
        search.addItem(tagItem)
        append(search, to: main)
        let windows = NSMenu(title: "Window")
        windows.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windows.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        windows.addItem(withTitle: "Next Tab", action: #selector(nextTab(_:)), keyEquivalent: "\t").target = self
        windows.items.last!.keyEquivalentModifierMask = [.control]
        let previous = windows.addItem(withTitle: "Previous Tab", action: #selector(previousTab(_:)), keyEquivalent: "\t")
        previous.keyEquivalentModifierMask = [.control, .shift]
        previous.target = self
        let numbered = NSMenu(title: "Go to Tab")
        for number in 1...9 {
            let item = numbered.addItem(withTitle: number == 9 ? "Last Tab" : "Tab \(number)", action: #selector(selectTabNumber(_:)), keyEquivalent: String(number))
            item.keyEquivalentModifierMask = [.command, .option]
            item.tag = number
            item.target = self
        }
        let numberedItem = NSMenuItem(title: "Go to Tab", action: nil, keyEquivalent: "")
        numberedItem.submenu = numbered
        windows.addItem(numberedItem)
        windows.addItem(withTitle: "Duplicate Tab", action: #selector(duplicateTab(_:)), keyEquivalent: "").target = self
        windows.addItem(withTitle: "Move Tab to New Window", action: #selector(detachTab(_:)), keyEquivalent: "").target = self
        windows.addItem(withTitle: "Merge All Windows", action: #selector(mergeWindows(_:)), keyEquivalent: "").target = self
        windows.addItem(.separator())
        windows.addItem(withTitle: "Enter Compact Overlay", action: #selector(ExplorerWindow.toggleCompactOverlay(_:)), keyEquivalent: "")
        windows.addItem(withTitle: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f").keyEquivalentModifierMask = [.control, .command]
        append(windows, to: main)
        NSApp.windowsMenu = windows
        NSApp.mainMenu = main
        ExplorerSettings.applySavedShortcuts()
    }
    private func append(_ menu: NSMenu, to main: NSMenu) {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        main.addItem(item)
    }

    private func addWindow(saved: SavedTab?, tab: Bool, restoring: Bool = false) {
        let previous = active
        let controller = windowFactory(saved)
        if restoring, let restored = saved?.group { controller.group = restored }
        else if tab, let previous { controller.group = previous.group }
        let defaults = UserDefaults.standard
        if tab, !restoring, defaults.string(forKey: "newTabPlacement") == "afterCurrent",
           let previous, let index = controllers.firstIndex(where: { $0 === previous }) {
            controllers.insert(controller, at: index + 1)
        } else { controllers.append(controller) }
        if !restoring, defaults.bool(forKey: "alwaysOpenDualPane"), controller.companion == nil {
            let destination = controller.history.location == .home
                ? NavigationHistory.Location.folder(FileManager.default.homeDirectoryForCurrentUser) : controller.history.location
            controller.openCompanion(destination)
        }
        if tab, let previous, !restoring || previous.group == controller.group {
            let previousWindow = previous.window as! FilesWindow
            controller.window!.setFrame(previousWindow.restorationFrame, display: false)
            if previous.isCompactOverlay { controller.setCompactOverlay(true) }
        }
        let switchToTab = defaults.object(forKey: "switchToNewTab") as? Bool ?? true
        if tab, !restoring, !switchToTab, let previous {
            controller.window!.orderOut(nil)
            selectWindow(previous.window!)
        } else { selectWindow(controller.window!) }
        saveSession()
    }
    func restoreSession(_ tabs: [SavedTab]) {
        var restored: [(tab: SavedTab, controller: ExplorerWindow)] = []
        for tab in tabs.prefix(20) {
            let controller = windowFactory(tab)
            controller.group = tab.group ?? restored.last?.controller.group ?? controller.group
            controllers.append(controller)
            restored.append((tab, controller))
        }
        var selections: [UUID: ExplorerWindow] = [:]
        for (group, items) in Dictionary(grouping: restored, by: { $0.controller.group }) {
            let marked = items.filter { $0.tab.isSelected == true }
            // Missing or ambiguous selection metadata retains the legacy last-tab fallback.
            selections[group] = (marked.count == 1 ? marked[0] : items.last!).controller
        }
        let selected = restored.filter { selections[$0.controller.group] === $0.controller }
        let activeMarkers = selected.filter { $0.tab.isActive == true }
        let active = activeMarkers.count == 1 ? activeMarkers[0]
            : selected.first { $0.controller.group == restored.last?.controller.group }
        for item in selected {
            selectWindow(item.controller.window!, activating: false)
            if item.tab.isMiniaturized == true { item.controller.window!.miniaturize(nil) }
        }
        activeTabID = active?.controller.id
        if let active, active.tab.isMiniaturized != true { selectWindow(active.controller.window!) }
        refreshTabHeaders()
    }
    @objc func newTab(_ sender: Any?) { addWindow(saved: nil, tab: true) }
    @objc func newWindow(_ sender: Any?) { addWindow(saved: nil, tab: false) }
    func openLocation(_ url: URL?, tab: Bool) {
        addWindow(saved: url.map { SavedTab(path: $0.path, options: BrowseOptions(), icons: false) }, tab: tab)
    }
    func application(_ application: NSApplication, open urls: [URL]) {
        let preferTabs = ExplorerSettingsValues(defaults: .standard).openFoldersInTabs
        for url in urls where url.isFileURL {
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map { $0.isDirectory == true && $0.isPackage != true } == true
            openLocation(isFolder ? url : url.deletingLastPathComponent(), tab: preferTabs)
        }
    }
    @objc func duplicateTab(_ sender: Any?) { if let active { duplicate(active) } }
    func duplicate(_ controller: ExplorerWindow) {
        selectWindow(controller.window!)
        addWindow(saved: controller.saved, tab: true)
    }
    @objc func reopenTab(_ sender: Any?) {
        guard let saved = closedTabs.popLast() else { return }
        addWindow(saved: saved, tab: false, restoring: true)
    }
    func remove(_ controller: ExplorerWindow) {
        if terminating { controllers.removeAll { $0 === controller }; return }
        closedTabs.append(controller.saved)
        if closedTabs.count > 20 { closedTabs.removeFirst() }
        controllers.removeAll { $0 === controller }
        if selectedTabs[controller.group] == controller.id { selectedTabs.removeValue(forKey: controller.group) }
        if controller.window!.isVisible, let next = controllers.last(where: { $0.group == controller.group }) {
            next.window!.setFrame(controller.window!.frame, display: false)
            selectWindow(next.window!)
        }
        if controllers.isEmpty { UserDefaults.standard.removeObject(forKey: "tabs") } else { saveSession() }
        Task { refreshTabHeaders() }
    }
    func refreshTabHeaders() {
        for controller in controllers {
            let window = controller.window!
            let group = controllers.filter { $0.group == controller.group }
            let selected = group.first(where: { $0.id == selectedTabs[controller.group] })?.window
                ?? group.first(where: { $0.window!.isVisible || $0.window!.isMiniaturized })?.window ?? window
            controller.headerTabs.update(windows: group.map { $0.window! }, selected: selected)
        }
    }
    func hideOtherTabs(in group: UUID, except selected: NSWindow) {
        selectedTabs[group] = controllers.first { $0.window === selected }?.id
        if selected.isKeyWindow || selected.isMainWindow { activeTabID = selectedTabs[group] }
        for controller in controllers where controller.group == group && controller.window !== selected {
            controller.window!.orderOut(nil)
        }
    }
    func selectWindow(_ window: NSWindow, activating: Bool = true) {
        let controller = controllers.first { $0.window === window }!
        if let previous = controllers.first(where: { $0.group == controller.group && ($0.window!.isVisible || $0.window!.isMiniaturized) && $0.window !== window }) {
            controller.setCompactOverlay(previous.isCompactOverlay)
            window.setFrame(previous.window!.frame, display: false)
        }
        hideOtherTabs(in: controller.group, except: window)
        if activating {
            activeTabID = controller.id
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        } else { window.orderBack(nil) }
        refreshTabHeaders()
    }
    @objc private func nextTab(_ sender: Any?) {
        guard let active else { return }
        let tabs = controllers.filter { $0.group == active.group }
        let current = tabs.firstIndex { $0 === active }!
        selectWindow(tabs[(current + 1) % tabs.count].window!)
    }
    @objc private func previousTab(_ sender: Any?) {
        guard let active else { return }
        let tabs = controllers.filter { $0.group == active.group }
        let current = tabs.firstIndex { $0 === active }!
        selectWindow(tabs[(current + tabs.count - 1) % tabs.count].window!)
    }
    @objc private func selectTabNumber(_ sender: NSMenuItem) {
        guard let active else { return }
        let tabs = controllers.filter { $0.group == active.group }
        let index = sender.tag == 9 ? tabs.count - 1 : sender.tag - 1
        if tabs.indices.contains(index) { selectWindow(tabs[index].window!) }
    }
    @objc private func detachTab(_ sender: Any?) {
        guard let active else { return }
        detach(active.id)
    }
    func moveTab(_ id: UUID, into group: UUID, before target: UUID? = nil) -> Bool {
        guard let controller = controllers.first(where: { $0.id == id }) else { return false }
        let oldGroup = controller.group
        let oldFrame = controller.window!.frame
        let destination = controllers.first { $0.group == group && $0.window!.isVisible }
        let destinationFrame = (destination?.window as? FilesWindow)?.restorationFrame
        let destinationCompact = destination?.isCompactOverlay ?? false
        var arrangement = TabArrangement(controllers.map { TabPlacement(id: $0.id, group: $0.group) })
        guard arrangement.move(id, into: group, before: target) else { return false }
        let byID = Dictionary(uniqueKeysWithValues: controllers.map { ($0.id, $0) })
        controllers = arrangement.tabs.map { placement in
            let tab = byID[placement.id]!
            tab.group = placement.group
            return tab
        }
        if oldGroup != group, let next = controllers.last(where: { $0.group == oldGroup }) {
            next.window!.setFrame(oldFrame, display: false)
            selectWindow(next.window!)
        }
        controller.setCompactOverlay(false)
        if let destinationFrame { controller.window!.setFrame(destinationFrame, display: false) }
        controller.setCompactOverlay(destinationCompact)
        selectWindow(controller.window!)
        saveSession()
        return true
    }
    func detach(_ id: UUID, at point: NSPoint? = nil) {
        guard let controller = controllers.first(where: { $0.id == id }) else { return }
        if controllers.filter({ $0.group == controller.group }).count > 1 {
            _ = moveTab(id, into: UUID())
        }
        let frame = controller.window!.frame
        var origin = point.map { NSPoint(x: $0.x - min(180, frame.width / 2), y: $0.y - frame.height + 24) }
            ?? NSPoint(x: frame.minX + 24, y: frame.minY - 24)
        let screen = NSScreen.screens.first { $0.frame.contains(point ?? origin) } ?? controller.window!.screen ?? NSScreen.main!
        origin.x = max(screen.visibleFrame.minX, min(origin.x, screen.visibleFrame.maxX - frame.width))
        origin.y = max(screen.visibleFrame.minY, min(origin.y, screen.visibleFrame.maxY - frame.height))
        controller.window!.setFrameOrigin(origin)
        selectWindow(controller.window!)
    }
    func closeOtherTabs(_ controller: ExplorerWindow, toRight: Bool = false) {
        let group = controllers.filter { $0.group == controller.group }
        guard let index = group.firstIndex(where: { $0 === controller }) else { return }
        let closing = group.enumerated().filter { $0.element !== controller && (!toRight || $0.offset > index) }.map(\.element)
        guard confirmClosingTabs(closing.count) else { return }
        for item in closing { item.window!.performClose(nil) }
        selectWindow(controller.window!)
    }
    func confirmClosingTabs(_ count: Int) -> Bool {
        guard count > 1, UserDefaults.standard.object(forKey: "confirmClosingMultipleTabs") as? Bool ?? true else { return true }
        let alert = NSAlert()
        alert.messageText = "Close \(count) tabs?"
        alert.informativeText = "You can reopen recently closed tabs from the Window menu."
        alert.addButton(withTitle: "Close Tabs")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    @objc private func mergeWindows(_ sender: Any?) {
        guard let destination = active else { return }
        for controller in controllers where controller.group != destination.group { _ = moveTab(controller.id, into: destination.group) }
        selectWindow(destination.window!)
    }
    func sessionTabs(keyWindow: NSWindow?, mainWindow: NSWindow?) -> [SavedTab] {
        let active = controllers.first { $0.window === keyWindow }
            ?? controllers.first { $0.window === mainWindow }
            ?? controllers.first { $0.id == activeTabID }
        var selections: [UUID: ExplorerWindow] = [:]
        for controller in controllers where controller.id == selectedTabs[controller.group]
            || controller.window!.isVisible || controller.window!.isMiniaturized {
            if selections[controller.group] == nil || controller.id == selectedTabs[controller.group] {
                selections[controller.group] = controller
            }
        }
        if let active { selections[active.group] = active }
        for controller in controllers.reversed() where selections[controller.group] == nil {
            selections[controller.group] = controller
        }
        let activeID = active?.id ?? controllers.last.flatMap { selections[$0.group]?.id }
        return controllers.map { controller in
            var tab = controller.saved
            let selected = selections[controller.group]!
            tab.windowFrame = selected.saved.windowFrame
            tab.isSelected = selected === controller
            tab.isActive = controller.id == activeID
            tab.isMiniaturized = selected === controller ? controller.window!.isMiniaturized : nil
            return tab
        }
    }
    func saveSession() {
        guard !controllers.isEmpty, !launching else { return }
        let tabs = sessionTabs(keyWindow: NSApp.keyWindow, mainWindow: NSApp.mainWindow)
        do { UserDefaults.standard.set(try JSONEncoder().encode(tabs), forKey: "tabs") }
        catch { active?.showError(error) }
    }
    func pin(_ url: URL) {
        insertFavorites([url])
    }
    func insertFavorites(_ urls: [URL], before target: URL? = nil) {
        let folders = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map { $0.isDirectory == true && $0.isPackage != true } == true }
        var arrangement = FavoriteLocations(favorites)
        arrangement.insert(folders, before: target)
        UserDefaults.standard.set(arrangement.urls.map(\.path), forKey: "favorites")
        controllers.forEach { $0.locationsChanged() }
    }
    func recordLocation(_ url: URL) {
        UserDefaults.standard.set(Array(([url.path] + recentFolders.filter { $0.path != url.path }.map(\.path)).prefix(20)), forKey: "recentFolders")
    }
    func rememberTags(_ tags: [FileTag]) {
        let previous = UserDefaults.standard.stringArray(forKey: "tagNames") ?? []
        let names = Set(previous + tags.map(\.name)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var colors = UserDefaults.standard.dictionary(forKey: "tagColors") as? [String: Int] ?? [:]
        let previousColors = colors
        for tag in tags { colors[tag.name] = tag.color }
        guard names != previous || colors != previousColors else { return }
        UserDefaults.standard.set(names, forKey: "tagNames")
        UserDefaults.standard.set(colors, forKey: "tagColors")
        controllers.forEach { $0.sidebar.reload() }
        if let menu = NSApp.mainMenu?.item(withTitle: "Search")?.submenu?.item(withTitle: "Tags")?.submenu {
            menu.removeAllItems()
            menu.addItem(withTitle: "All Tags", action: #selector(ExplorerWindow.filterTag(_:)), keyEquivalent: "")
            for tag in knownTags { menu.addItem(withTitle: tag.name, action: #selector(ExplorerWindow.filterTag(_:)), keyEquivalent: "").representedObject = tag.name }
        }
    }
    @discardableResult func dropFiles(_ urls: [URL], into controller: ExplorerWindow, folder: URL, modifiers: NSEvent.ModifierFlags, sourceMask: NSDragOperation) -> Bool {
        guard controller.fileCommandsAllowed, !isOperating, ejecting.isEmpty, !urls.isEmpty else { return false }
        let volume = try? folder.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject
        let sameVolume = volume != nil && urls.allSatisfy { (try? $0.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject) == volume }
        let mode: TransferMode = modifiers.contains(.option) || !sourceMask.contains(.move) ? .copy : modifiers.contains(.command) || sameVolume ? .move : .copy
        controller.transfer(urls, to: folder, mode: mode)
        return true
    }
    func unpin(_ url: URL) {
        UserDefaults.standard.set(favorites.filter { $0 != url }.map(\.path), forKey: "favorites")
        controllers.forEach { $0.locationsChanged() }
    }
    func recordRecent(_ url: URL) {
        UserDefaults.standard.set(Array(([url] + recent.filter { $0 != url }).prefix(30)).map(\.path), forKey: "recent")
        controllers.filter { $0.history.location == .home }.forEach { $0.browser.displayHome(application: self) }
    }
    func clearRecent() {
        UserDefaults.standard.removeObject(forKey: "recent")
        controllers.filter { $0.history.location == .home }.forEach { $0.browser.displayHome(application: self) }
    }

    func refreshLocations() {
        do { cloudDrives = try CloudDrive.discover(); cloudDiscoveryError = nil }
        catch { cloudDiscoveryError = error.localizedDescription }
        volumes = MountedVolume.mounted()
        controllers.forEach { $0.locationsChanged() }
    }
    @objc private func volumeNotification(_ notification: Notification) {
        if notification.name == NSWorkspace.didUnmountNotification, let url = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL {
            controllers.forEach { $0.releaseVolume(url); $0.volumeRemoved(url) }
        }
        refreshLocations()
    }
    private func watchCloudLocations() {
        cloudWatcher?.cancel()
        let storage = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/CloudStorage")
        let watched = FileManager.default.fileExists(atPath: storage.path) ? storage : storage.deletingLastPathComponent()
        let descriptor = Darwin.open(watched.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in Task { @MainActor in
            guard let self else { return }
            self.locationsTask?.cancel()
            self.locationsTask = Task {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                self.refreshLocations()
                self.watchCloudLocations()
            }
        } }
        source.setCancelHandler { Darwin.close(descriptor) }
        source.resume()
        cloudWatcher = source
    }
    func eject(_ url: URL) {
        guard !isOperating, !ejecting.contains(url), volumes.contains(where: { $0.url == url && $0.canEject }) else { return }
        ejecting.insert(url)
        controllers.forEach { $0.releaseVolume(url); $0.locationsChanged() }
        Task {
            do {
                // Cancellation handlers release directory descriptors before macOS checks for open files.
                try await Task.sleep(for: .milliseconds(100))
                try await Task.detached { try NSWorkspace.shared.unmountAndEjectDevice(at: url) }.value
                controllers.forEach { $0.volumeRemoved(url) }
            } catch {
                controllers.forEach { $0.resumeVolume(url) }
                active?.showError(error)
            }
            ejecting.remove(url)
            refreshLocations()
        }
    }

    func runOperation(refreshAll: Bool = true, _ work: @escaping @MainActor () async throws -> Void) {
        guard operationTask == nil, ejecting.isEmpty else { return }
        currentOperationID = nil
        isStoppingOperation = false
        operationTask = Task { [weak self] in
            do { try await work() }
            catch is CancellationError { self?.controllers.forEach { $0.browser.status.stringValue = "Operation cancelled" } }
            catch { self?.active?.showError(error) }
            guard let self else { return }
            self.operationTask = nil
            self.currentOperationID = nil
            self.isStoppingOperation = false
            for controller in self.controllers {
                if refreshAll { controller.refresh(nil); controller.companion?.refresh() }
                controller.validateCommands()
            }
            self.updateActivity()
        }
        controllers.forEach { $0.validateCommands() }
        updateActivity()
    }
    func reconcileFileUndo(_ report: FileUndoReport, captured actions: [UndoAction]) -> FileUndoSessionReport? {
        if report.rejectionPhase != .preflight,
           let index = undoStack.firstIndex(where: { $0.map(\.receiptID) == actions.map(\.receiptID) }) {
            undoStack.remove(at: index)
        }
        guard report.rejectionPhase != nil else { return nil }
        let retained = FileUndoSessionReport(report: report)
        fileUndoReports.insert(retained, at: 0)
        updateActivity()
        return retained
    }

    func retainTagOutcome(_ result: OperationResult, changes: [TagChange]) -> String? {
        tagOutcomes.append(result)
        let safe = result.undo.filter { $0.tagReceipt?.verified == true }
        quarantinedTagUndo += result.undo.filter { $0.tagReceipt?.verified == false }
        if !safe.isEmpty { undoStack.append(safe) }
        updateOperation(result.record)
        for (change, outcome) in zip(changes, result.tagResults ?? []) {
            if outcome.outcome == .changed || outcome.outcome == .unchanged { rememberTags(change.replacement) }
        }
        var messages = zip(result.record.items, result.tagResults ?? []).compactMap { item, outcome -> String? in
            guard outcome.outcome != .changed && outcome.outcome != .unchanged else { return nil }
            return "\(item.source.lastPathComponent): \(tagEditOutcomeMessage(outcome))"
        }
        if result.persistenceError != nil {
            messages.append("Operation history could not be saved. Successful writes and available Undo actions are retained for this session.")
        }
        return messages.isEmpty ? nil : messages.joined(separator: "\n")
    }

    func retainTagUndoOutcome(_ result: TagUndoResult) {
        tagUndoOutcomes.append(result)
        quarantinedTagUndo += result.quarantined
        // The operation lifetime prevents another command from changing this group.
        undoStack.removeLast()
        if !result.remaining.isEmpty { undoStack.append(result.remaining) }
    }

    @discardableResult
    func applyTagEdit(_ session: TagEditSession, changes: [TagChange],
                      completion: @escaping @MainActor (String?) -> Void) -> Bool {
        guard !isOperating, ejecting.isEmpty else { return false }
        runOperation(refreshAll: false) { [self] in
            do {
                let result = try await operations.mutateTags(changes, in: session.scope,
                    isCancelled: { Task.isCancelled })
                let message = retainTagOutcome(result, changes: changes)
                completion(message)
            } catch { completion(tagEditFailureMessage(error)) }
        }
        return true
    }

    func updateOperation(_ record: OperationRecord) {
        records.removeAll { $0.id == record.id }
        records.insert(record, at: 0)
        if isOperating { currentOperationID = record.finished == nil ? record.id : nil }
        updateActivity()
    }
    @objc private func cancelOperation(_ sender: Any?) {
        guard isOperating, !isStoppingOperation else { return }
        isStoppingOperation = true
        operationTask?.cancel()
        updateActivity()
    }

    @objc func showActivity(_ sender: Any?) {
        if activityPanel == nil {
            activityPanel = ActivityPanel { [weak self] in self?.cancelOperation(nil) }
        }
        updateActivity()
        activityPanel!.showWindow(nil)
        activityPanel!.window!.makeKeyAndOrderFront(nil)
    }
    private func updateActivity() {
        let current = records.first { $0.id == currentOperationID }
        activityPanel?.update(records: records, undoReports: fileUndoReports, activeID: currentOperationID, isOperating: isOperating, isStopping: isStoppingOperation)
        liveTransfer.update(record: current, isOperating: isOperating, isStopping: isStoppingOperation)
        let attention = !fileUndoReports.isEmpty || records.contains { ActivityOutcome(record: $0, isActive: false).needsAttention }
        var title = isOperating ? "Working…" : attention ? "Activity · needs attention" : "Activity"
        if isStoppingOperation { title = "Stopping…" }
        else if let current, isOperating {
            title = current.title
            if current.transferProgress?.phase == "verifying" { title += " · Verifying" }
            else if let fraction = current.transferProgress?.fractionCompleted { title += " · \(Int(fraction * 100))%" }
        }
        for controller in controllers {
            controller.browser.activity.title = title
            controller.companion?.browser.activity.title = title
            if let item = controller.window?.toolbar?.items.first(where: { $0.itemIdentifier.rawValue == "activity" }) {
                item.label = title
                item.toolTip = title + " — Show File Activity"
            }
        }
    }

    @objc func showSettings(_ sender: Any?) {
        if let settingsController { settingsController.showWindow(nil); settingsController.window?.makeKeyAndOrderFront(nil); return }
        let controller = ExplorerSettings(terminalApps: terminalApps, currentFolder: { [weak self] in self?.active?.commandLocation }) { [weak self] values, key in
            self?.applySettings(values, changedKey: key)
        }
        settingsController = controller
        settingsPanel = controller.window
        controller.showWindow(nil); controller.window?.makeKeyAndOrderFront(nil)
    }
    func applySettings(_ values: ExplorerSettingsValues, changedKey key: String) {
        if key == "explorerTheme" { values.applyAppearance() }
        let reloadListing = ["defaultSortField", "defaultSortAscending", "foldersFirst", "showHiddenFiles",
                             "rememberFolderLayout", "adaptiveLayout"].contains(key)
        for controller in controllers {
            values.apply(to: controller, changedKey: key)
            controller.applyPresentationSettings(values, changedKey: key)
            if reloadListing {
                controller.refresh(nil)
                controller.companion?.refresh()
            } else if key == "hideExtensions" {
                controller.browser.refreshLabels(application: self)
                controller.companion?.browser.refreshLabels(application: self)
            }
        }
        refreshTabHeaders()
        saveSession()
    }
    @objc private func toggleRestore(_ sender: NSButton) { UserDefaults.standard.set(sender.state != .on, forKey: "disableRestore") }
    @objc private func selectTerminal(_ sender: NSMenuItem) { UserDefaults.standard.set((sender.representedObject as! URL).path, forKey: "terminalApp") }
    @objc func chooseTerminal(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.applicationBundle]
        panel.prompt = "Use Terminal App"
        panel.beginSheetModal(for: settingsPanel ?? active!.window!) { [weak self] response in
            if response == .OK, let url = panel.url {
                UserDefaults.standard.set(url.path, forKey: "terminalApp")
                self?.settingsPanel?.close()
                self?.settingsPanel = nil
            }
        }
    }
    @objc private func setStartupFolder(_ sender: Any?) { if let path = active?.history.current?.path { UserDefaults.standard.set(path, forKey: "startupFolder"); UserDefaults.standard.set(true, forKey: "disableRestore") } }
    @objc private func clearStartupFolder(_ sender: Any?) { UserDefaults.standard.removeObject(forKey: "startupFolder"); UserDefaults.standard.set(true, forKey: "disableRestore") }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if !ejecting.isEmpty {
            let alert = NSAlert()
            alert.messageText = "A disk is being ejected"
            alert.informativeText = "Wait for macOS to finish ejecting it before quitting."
            alert.runModal()
            return .terminateCancel
        }
        guard !isOperating else {
            let alert = NSAlert()
            alert.messageText = "A file operation is still running"
            alert.informativeText = "Wait for it to finish, or stop it from File Activity before quitting."
            alert.addButton(withTitle: "Show Activity")
            alert.runModal()
            showActivity(nil)
            return .terminateCancel
        }
        terminating = true
        saveSession()
        return .terminateNow
    }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { if !flag { newWindow(nil) }; return true }
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(selectTabNumber(_:)) {
            let count = active.map { selected in controllers.filter { $0.group == selected.group }.count } ?? 0
            return count > 0 && (item.tag == 9 || item.tag <= count)
        }
        if item.action == #selector(reopenTab(_:)) { return !closedTabs.isEmpty }
        if item.action == #selector(nextTab(_:)) || item.action == #selector(previousTab(_:)) || item.action == #selector(detachTab(_:)) {
            return active.map { selected in controllers.filter { $0.group == selected.group }.count > 1 } ?? false
        }
        if item.action == #selector(mergeWindows(_:)) { return Set(controllers.map(\.group)).count > 1 }
        return true
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === navigationMenu else { return }
        let address = active.map { $0.secondaryIsActive ? $0.companion?.address ?? $0.address : $0.address }
        for (title, direction) in [("Back History", NavigationHistory.Direction.back), ("Forward History", .forward)] {
            guard let item = menu.items.first(where: { $0.title == title }) else { continue }
            let history = address?.historyMenu(in: direction)
            if item.submenu !== history { item.submenu = history }
        }
    }
}

@main
struct MacExplorer {
    @MainActor static func main() {
        let application = NSApplication.shared
        application.setActivationPolicy(.regular)
        let delegate = ExplorerApp()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}
