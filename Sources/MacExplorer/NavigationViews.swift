import AppKit
import ExplorerCore
import QuickLookUI

@MainActor
final class FolderNode: NSObject {
    let title: String
    let url: URL?
    let symbol: String
    let section: Bool
    var tag: FileTag?
    var allTags = false
    var canEject = false
    var children: [FolderNode] = []
    var loaded = false
    init(_ title: String, url: URL? = nil, symbol: String = "folder", section: Bool = false) {
        self.title = title
        self.url = url
        self.symbol = symbol
        self.section = section
    }
}

@MainActor
final class FolderOutline: NSOutlineView {
    var cancelSpring: (() -> Void)?
    var openInNewTab: ((URL) -> Void)?
    private var tabPress: (press: LocationTabPress, frame: NSRect, node: FolderNode)?

    override func mouseDown(with event: NSEvent) {
        if !beginTabPress(event) { super.mouseDown(with: event) }
    }

    override func mouseDragged(with event: NSEvent) {
        if tabPress?.press.buttonNumber != 0 { super.mouseDragged(with: event) }
    }

    override func mouseUp(with event: NSEvent) {
        guard tabPress?.press.buttonNumber == 0 else { super.mouseUp(with: event); return }
        finishTabPress(event)
    }

    override func otherMouseDown(with event: NSEvent) {
        if !beginTabPress(event) { super.otherMouseDown(with: event) }
    }

    override func otherMouseDragged(with event: NSEvent) {
        if event.buttonNumber != 2 || tabPress?.press.buttonNumber != 2 { super.otherMouseDragged(with: event) }
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2, tabPress?.press.buttonNumber == 2 else { super.otherMouseUp(with: event); return }
        finishTabPress(event)
    }

    func locationTabURL(at point: NSPoint) -> URL? {
        let row = row(at: point)
        guard bounds.contains(point), row >= 0, !frameOfOutlineCell(atRow: row).contains(point),
              let node = item(atRow: row) as? FolderNode, !node.section, node.tag == nil, !node.allTags,
              let url = node.url, url.isFileURL else { return nil }
        var hit = hitTest(convert(point, to: superview))
        while let view = hit, view !== self {
            if view is NSButton { return nil }
            hit = view.superview
        }
        return url
    }

    private func beginTabPress(_ event: NSEvent) -> Bool {
        tabPress = nil
        let point = convert(event.locationInWindow, from: nil)
        guard openInNewTab != nil, let press = LocationTabPress(event: event, url: locationTabURL(at: point)),
              let node = item(atRow: row(at: point)) as? FolderNode else { return false }
        // A reload can replace a row without changing its frame or URL.
        tabPress = (press, rect(ofRow: row(at: point)), node)
        cancelSpring?()
        return true
    }

    private func finishTabPress(_ event: NSEvent) {
        let pending = tabPress
        tabPress = nil
        let point = convert(event.locationInWindow, from: nil)
        guard let pending, pending.press.matchesRelease(event), pending.frame.contains(point),
              locationTabURL(at: point) == pending.press.url,
              let node = item(atRow: row(at: point)) as? FolderNode, node === pending.node else { return }
        openInNewTab?(pending.press.url)
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        cancelSpring?()
        super.draggingExited(sender)
    }
}

@MainActor
final class FolderTree: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    var standardLocations: @MainActor () -> [(String, URL)] = { HomeLocations.standard }
    let outline = FolderOutline()
    private var roots: [FolderNode] = []
    private let reader = DirectoryReader()
    var navigate: ((URL?) -> Void)?
    var openInNewTab: ((URL) -> Void)?
    var filterTag: ((String?) -> Void)?
    var findTagInFolders: ((String) -> Void)?
    var canFilterTag: (() -> Bool)?
    var canReceiveFiles: (() -> Bool)?
    var routeIdentity: (() -> UUID)?
    private(set) var selectedTag: String?
    private var tagSelectionActive = false
    private var selectedLocation: URL?
    private let sections = LocationSections(key: "sidebar.sections", titles: ["Favorites", "Useful Locations", "Cloud Drives", "Locations", "Tags"])

    func selectTag(_ name: String?) {
        selectedTag = name
        tagSelectionActive = true
        restoreSelection()
    }

    private func restoreSelection() {
        guard isViewLoaded else { return }
        updatingSelection = true
        let row = (0..<outline.numberOfRows).first { row in
            guard let node = outline.item(atRow: row) as? FolderNode, !node.section else { return false }
            if tagSelectionActive { return selectedTag.map { node.tag?.name == $0 } ?? node.allTags }
            return node.tag == nil && !node.allTags && node.url?.standardizedFileURL == selectedLocation?.standardizedFileURL
        }
        if let row { outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        else { outline.deselectAll(nil) }
        updatingSelection = false
    }
    var favorites: [URL] = []
    var cloudDrives: [CloudDrive] = []
    var volumes: [MountedVolume] = []
    var ejecting: Set<URL> = []
    private var updatingSelection = false
    private var contextNode: FolderNode?
    var receiveDrop: (([URL], URL, NSEvent.ModifierFlags, NSDragOperation) -> Bool)?
    private var springTask: Task<Void, Never>?
    private var springNode: FolderNode?
    private static let favoriteDrag = NSPasteboard.PasteboardType("local.mac-explorer.favorite")

    override func loadView() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        outline.addTableColumn(NSTableColumn(identifier: .init("Folders")))
        outline.outlineTableColumn = outline.tableColumns[0]
        outline.headerView = nil
        outline.style = .sourceList
        outline.rowSizeStyle = .medium
        outline.indentationPerLevel = 14
        outline.dataSource = self
        outline.delegate = self
        outline.cancelSpring = { [weak self] in self?.springTask?.cancel(); self?.springNode = nil }
        outline.openInNewTab = { [weak self] url in self?.openInNewTab?(url) }
        outline.backgroundColor = .clear
        outline.setAccessibilityLabel("Folders and volumes")
        let menu = NSMenu()
        menu.delegate = self
        outline.menu = menu
        outline.registerForDraggedTypes([.fileURL, Self.favoriteDrag])
        outline.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)
        scroll.documentView = outline
        view = scroll
        reload()
    }

    func reload() {
        guard isViewLoaded else { return }
        var existing: [URL: FolderNode] = [:]
        var expanded: Set<URL> = []
        func remember(_ nodes: [FolderNode]) {
            for node in nodes {
                if let url = node.url { existing[url] = node; if outline.isItemExpanded(node) { expanded.insert(url) } }
                remember(node.children)
            }
        }
        remember(roots)
        func folder(_ title: String, _ url: URL, _ symbol: String) -> FolderNode {
            existing[url] ?? FolderNode(title, url: url, symbol: symbol)
        }
        let favoriteRoot = FolderNode("Favorites", section: true)
        favoriteRoot.children = favorites.map {
            let home = $0 == FileManager.default.homeDirectoryForCurrentUser
            return folder(home ? "Home Folder" : $0.lastPathComponent, $0, home ? "house" : "folder")
        }
        favoriteRoot.loaded = true
        let locations = FolderNode("Locations", section: true)
        locations.children = volumes.map {
            let node = folder($0.title, $0.url, $0.url.path == "/" ? "internaldrive" : ($0.isLocal ? "externaldrive" : "network"))
            node.canEject = $0.canEject
            return node
        }
        locations.loaded = true
        let cloud = FolderNode("Cloud Drives", section: true)
        cloud.children = cloudDrives.map { folder($0.title, $0.url, "icloud") }
        cloud.loaded = true
        let useful = FolderNode("Useful Locations", section: true)
        useful.children = standardLocations().filter { !favorites.contains($0.1) }.map { folder($0.0, $0.1, "folder") }
        useful.loaded = true
        let tags = FolderNode("Tags", section: true)
        let all = FolderNode("All Tags", symbol: "tag")
        all.allTags = true
        tags.children = [all] + ((NSApp.delegate as? ExplorerApp)?.knownTags ?? []).map { tag in
            let node = FolderNode(tag.name, symbol: "circle.fill")
            node.tag = tag
            return node
        }
        tags.loaded = true
        let groups = [favoriteRoot, useful, cloud, locations, tags]
        roots = [FolderNode("Home", symbol: "house")] + sections.order.compactMap { title in
            sections.visible(title) ? groups.first { $0.title == title } : nil
        }
        updatingSelection = true
        outline.reloadData()
        outline.expandItem(useful)
        outline.expandItem(favoriteRoot)
        outline.expandItem(cloud)
        outline.expandItem(locations)
        outline.expandItem(tags)
        for url in expanded { if let node = existing[url] { outline.expandItem(node) } }
        updatingSelection = false
        restoreSelection()
    }

    func select(_ url: URL?) {
        selectedLocation = url
        selectedTag = nil
        tagSelectionActive = false
        restoreSelection()
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { (item as? FolderNode)?.children.count ?? roots.count }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { ((item as? FolderNode)?.children ?? roots)[index] }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        let node = item as! FolderNode
        return node.section || node.url != nil && (!node.loaded || !node.children.isEmpty)
    }
    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool { (item as! FolderNode).section }
    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        guard let node = item as? FolderNode else { return false }
        return !node.section && ((node.tag == nil && !node.allTags) || canFilterTag?() == true)
    }

    func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool {
        let node = item as! FolderNode
        guard !node.loaded, let url = node.url else { return true }
        node.loaded = true
        Task { [weak self, reader] in
            do {
                try await reader.read(url, options: BrowseOptions()) { snapshot in
                    guard snapshot.finished else { return }
                    await MainActor.run {
                        guard let self else { return }
                        node.children = snapshot.entries.filter(\.canBrowse).map { FolderNode($0.name, url: $0.url) }
                        self.outline.reloadItem(node, reloadChildren: true)
                        self.outline.expandItem(node)
                    }
                }
            } catch {
                node.children = [FolderNode("Unavailable: \(error.localizedDescription)", section: true)]
                self?.outline.reloadItem(node, reloadChildren: true)
            }
        }
        return false
    }

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        let node = item as! FolderNode
        guard let url = node.url else { return nil }
        let value = NSPasteboardItem()
        value.setString(url.absoluteString, forType: .fileURL)
        if favorites.contains(url) { value.setString(url.path, forType: Self.favoriteDrag) }
        return value
    }
    func outlineView(_ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo, proposedItem item: Any?, proposedChildIndex index: Int) -> NSDragOperation {
        guard canReceiveFiles?() == true else { cancelPendingNavigation(); return [] }
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty,
              !(NSApp.delegate as! ExplorerApp).isOperating else { return [] }
        let node = item as? FolderNode
        if node?.section == true, node?.title == "Favorites" {
            springNode = nil
            springTask?.cancel()
            guard urls.allSatisfy({ (try? $0.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map { $0.isDirectory == true && $0.isPackage != true } == true }) else { return [] }
            return info.draggingPasteboard.availableType(from: [Self.favoriteDrag]) != nil ? .move : .copy
        }
        guard let node, let url = node.url, index == NSOutlineViewDropOnItemIndex else { springTask?.cancel(); springNode = nil; return [] }
        guard (try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])).map({ $0.isDirectory == true && $0.isPackage != true }) == true else { return [] }
        if springNode !== node {
            springTask?.cancel()
            springNode = node
            let identity = routeIdentity?()
            springTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: .milliseconds(750))
                    guard let self, !Task.isCancelled, self.springNode === node,
                          self.canReceiveFiles?() == true, self.routeIdentity?() == identity else { return }
                    self.outline.expandItem(node)
                    self.navigate?(url)
                } catch is CancellationError { return }
                catch { (self?.view.window?.windowController as? ExplorerWindow)?.showError(error) }
            }
        }
        return info.draggingSourceOperationMask.contains(.move) && !NSEvent.modifierFlags.contains(.option) ? .move : .copy
    }
    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
        guard canReceiveFiles?() == true else { cancelPendingNavigation(); return false }
        springTask?.cancel()
        springNode = nil
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], let node = item as? FolderNode else { return false }
        if node.section, node.title == "Favorites" {
            let before = index >= 0 && index < node.children.count ? node.children[index].url : nil
            (NSApp.delegate as! ExplorerApp).insertFavorites(urls, before: before)
            return true
        }
        guard let folder = node.url else { return false }
        return receiveDrop?(urls, folder, NSEvent.modifierFlags, info.draggingSourceOperationMask) ?? false
    }
    func outlineView(_ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        springTask?.cancel()
        springNode = nil
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !updatingSelection else { return }
        guard let node = outline.item(atRow: outline.selectedRow) as? FolderNode, !node.section else { return }
        if (node.tag != nil || node.allTags), canFilterTag?() != true { restoreSelection(); return }
        if let tag = node.tag {
            selectedTag = tag.name
            tagSelectionActive = true
            filterTag?(tag.name)
        } else if node.allTags {
            selectedTag = nil
            tagSelectionActive = true
            filterTag?(nil)
        } else {
            tagSelectionActive = false
            selectedTag = nil
            selectedLocation = node.url
            navigate?(node.url)
        }
    }

    func cancelPendingNavigation() {
        springTask?.cancel()
        springTask = nil
        springNode = nil
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let node = item as! FolderNode
        if node.section { return NSTextField(labelWithString: node.title) }
        let cell = NSTableCellView()
        if let volume = volumes.first(where: { $0.url == node.url }), let available = volume.availableCapacity {
            cell.toolTip = "\(volume.title): \(ByteCountFormatter.string(fromByteCount: available, countStyle: .file)) available"
            cell.setAccessibilityHelp(cell.toolTip)
        } else { cell.toolTip = node.url?.path }

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: node.symbol, accessibilityDescription: nil)
        let colors: [NSColor] = [.secondaryLabelColor, .systemGray, .systemGreen, .systemPurple, .systemBlue, .systemYellow, .systemRed, .systemOrange]
        icon.contentTintColor = node.tag.map { colors[min(max($0.color, 0), colors.count - 1)] } ?? .controlAccentColor
        let label = NSTextField(labelWithString: node.title)
        label.lineBreakMode = .byTruncatingMiddle
        for subview in [icon, label] as [NSView] { subview.translatesAutoresizingMaskIntoConstraints = false; cell.addSubview(subview) }
        cell.textField = label
        cell.imageView = icon
        var trailing = cell.trailingAnchor
        if node.canEject, let url = node.url {
            let eject = LocationButton(image: NSImage(systemSymbolName: "eject", accessibilityDescription: "Eject \(node.title)")!, target: self, action: #selector(ejectVolume(_:)))
            eject.url = url
            eject.bezelStyle = .accessoryBarAction
            eject.controlSize = .small
            eject.setAccessibilityLabel("Eject \(node.title)")
            eject.toolTip = "Eject \(node.title)"
            eject.isEnabled = !ejecting.contains(url) && !(NSApp.delegate as! ExplorerApp).isOperating
            eject.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(eject)
            NSLayoutConstraint.activate([eject.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -2), eject.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
            trailing = eject.leadingAnchor
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2), icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18), icon.heightAnchor.constraint(equalToConstant: 18),
            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 7), label.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            label.trailingAnchor.constraint(equalTo: trailing, constant: -4)
        ])
        return cell
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        contextNode = outline.item(atRow: outline.clickedRow) as? FolderNode
        menu.removeAllItems()
        menu.addItem(withTitle: "Connect to Server…", action: #selector(connectServer(_:)), keyEquivalent: "").target = self
        let customize = NSMenuItem(title: "Customize Sidebar", action: nil, keyEquivalent: "")
        customize.submenu = sections.menu { [weak self] in self?.reload() }
        menu.addItem(customize)
        if let node = contextNode, node.section, sections.titles.contains(node.title) {
            menu.addItem(LocationMenuItem("Hide " + node.title) { [weak self] in
                guard let self else { return }
                var hidden = UserDefaults.standard.stringArray(forKey: "sidebar.sections.hidden") ?? []
                hidden.append(node.title)
                UserDefaults.standard.set(hidden, forKey: "sidebar.sections.hidden")
                self.reload()
            })
        }
        if let tag = contextNode?.tag {
            menu.addItem(.separator())
            menu.addItem(LocationMenuItem("Find in Folders…") { [weak self] in self?.findTagInFolders?(tag.name) })
            return
        }
        guard let node = contextNode, !node.section, node.tag == nil, !node.allTags else { return }
        menu.addItem(.separator())

        menu.addItem(withTitle: "Open in New Tab", action: #selector(openNewTab(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open in New Window", action: #selector(openNewWindow(_:)), keyEquivalent: "").target = self
        if let url = node.url {
            menu.addItem(withTitle: "Show in Finder", action: #selector(revealLocation(_:)), keyEquivalent: "").target = self
            if favorites.contains(url) { menu.addItem(withTitle: "Unpin from Sidebar", action: #selector(removeFavorite(_:)), keyEquivalent: "").target = self }
            else { menu.addItem(withTitle: "Pin to Sidebar", action: #selector(pinLocation(_:)), keyEquivalent: "").target = self }
            if node.canEject {
                menu.addItem(.separator())
                let item = menu.addItem(withTitle: "Eject \(node.title)", action: #selector(ejectLocation(_:)), keyEquivalent: "")
                item.target = self
                item.isEnabled = !ejecting.contains(url) && !(NSApp.delegate as! ExplorerApp).isOperating
            }
        }
    }
    @objc private func pinLocation(_ sender: Any?) { if let url = contextNode?.url { (NSApp.delegate as? ExplorerApp)?.pin(url) } }
    @objc private func connectServer(_ sender: Any?) { HomeLocations.connect(from: view.window) }
    @objc private func openNewTab(_ sender: Any?) { (NSApp.delegate as! ExplorerApp).openLocation(contextNode?.url, tab: true) }
    @objc private func openNewWindow(_ sender: Any?) { (NSApp.delegate as! ExplorerApp).openLocation(contextNode?.url, tab: false) }
    @objc private func revealLocation(_ sender: Any?) { if let url = contextNode?.url { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
    @objc private func removeFavorite(_ sender: Any?) { if let url = contextNode?.url { (NSApp.delegate as! ExplorerApp).unpin(url) } }
    @objc private func ejectLocation(_ sender: Any?) { if let url = contextNode?.url { (NSApp.delegate as! ExplorerApp).eject(url) } }
    @objc private func ejectVolume(_ sender: LocationButton) { (NSApp.delegate as! ExplorerApp).eject(sender.url) }
}

@MainActor
final class FileInspector: NSViewController {
    private final class Surface: NSView {
        var visibilityChanged: (() -> Void)?
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); visibilityChanged?() }
        override func viewDidHide() { super.viewDidHide(); visibilityChanged?() }
        override func viewDidUnhide() { super.viewDidUnhide(); visibilityChanged?() }
    }

    private let icon = NSImageView()
    private let heading = NSTextField(wrappingLabelWithString: "Select an item")
    private let metadata = NSTextField(wrappingLabelWithString: "")
    private let preview = NSButton(title: "Quick Look", target: nil, action: #selector(ExplorerWindow.quickLook(_:)))
    private let dateRenderer: DateLabelRenderer
    private let dateNow: () -> Date
    private let readIcon: (URL) -> NSImage
    private(set) var dateTimeFormat: DateTimeFormat
    private(set) var entries: [FileEntry] = []
    private(set) var git: GitSnapshot?
    private var metadataPrefix = ""
    private var metadataSuffix = ""
    private var dateTimer: Timer?
    private(set) var dateClockGeneration: UUID?
    private var observers: [any NSObjectProtocol] = []
    private var datesMayAppear = false
    private var isClosed = false
    var presentationAllowed: () -> Bool = { true }
    var dateClockIsRunning: Bool { dateTimer != nil }

    init(dateTimeFormat: DateTimeFormat = .application,
         dateRenderer: DateLabelRenderer = DateLabelRenderer(), dateNow: @escaping () -> Date = Date.init,
         readIcon: @escaping (URL) -> NSImage = { NSWorkspace.shared.icon(forFile: $0.path) }) {
        self.dateTimeFormat = dateTimeFormat
        self.dateRenderer = dateRenderer
        self.dateNow = dateNow
        self.readIcon = readIcon
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let surface = Surface()
        surface.visibilityChanged = { [weak self] in self?.synchronizeDateClock() }
        view = surface
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                     NSWindow.willCloseNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] notification in
                let window = notification.object as? NSWindow
                MainActor.assumeIsolated {
                    guard let self, window === self.view.window else { return }
                    if name == NSWindow.willCloseNotification { self.closePresentation() }
                    else { self.synchronizeDateClock() }
                }
            })
        }
        let stack = NSStackView(views: [icon, heading, metadata, preview])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 18
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        metadata.font = .systemFont(ofSize: 12)
        metadata.textColor = .secondaryLabelColor
        preview.bezelStyle = .push
        icon.imageScaling = .scaleProportionallyUpOrDown
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20), stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20),
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 24),
            icon.heightAnchor.constraint(equalToConstant: 96), icon.widthAnchor.constraint(equalToConstant: 96)
        ])
        renderSelection()
    }

    func update(_ entries: [FileEntry], git: GitSnapshot? = nil) {
        stopDateClock()
        self.entries = entries
        self.git = git
        metadataPrefix = ""
        metadataSuffix = ""
        if let item = entries.first, entries.count == 1 {
            metadataPrefix = "\(item.kind)\n\(item.isDirectory ? "" : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))\n\nModified\n"
            metadataSuffix = "\n\nLocation\n\(item.url.deletingLastPathComponent().path)" + (item.isPlaceholder ? "\n\nStored in iCloud. Opening or previewing may download this item." : "")
            if !item.tags.isEmpty { metadataSuffix += "\n\nTags\n" + item.tags.map(\.name).joined(separator: ", ") }
            if let git, item.url.isWithin(git.root) { metadataSuffix += "\n\nGit\n\(git.branch)\n\(git.itemStatus(for: item.url).title)\n" + (git.message ?? "No commits yet") + (git.author.map { "\n\($0)" } ?? "") }
        }
        renderSelection()
        synchronizeDateClock()
    }

    private func renderSelection() {
        guard isViewLoaded else { return }
        preview.isEnabled = !entries.isEmpty
        if let item = entries.first, entries.count == 1 {
            icon.image = readIcon(item.url)
            heading.stringValue = item.name
            refreshDateLabels()
        } else {
            icon.image = NSImage(systemSymbolName: entries.isEmpty ? "doc" : "doc.on.doc", accessibilityDescription: nil)
            heading.stringValue = entries.isEmpty ? "Select an item" : "\(entries.count) items selected"
            metadata.stringValue = entries.isEmpty ? "Select a file or folder to see its details." : "\(entries.filter(\.isDirectory).count) folders\n\(ByteCountFormatter.string(fromByteCount: entries.filter { !$0.isDirectory }.reduce(0) { $0 + $1.size }, countStyle: .file)) in files"
        }
    }

    func setDateTimeFormat(_ format: DateTimeFormat) {
        guard dateTimeFormat != format else { return }
        stopDateClock()
        dateTimeFormat = format
        refreshDateLabels()
        synchronizeDateClock()
    }

    private func refreshDateLabels() {
        guard isViewLoaded, entries.count == 1, let item = entries.first else { return }
        let snapshot = dateRenderer.snapshot(format: dateTimeFormat, now: dateNow())
        metadata.stringValue = metadataPrefix + snapshot.longString(from: item.modified) + "\n\nCreated\n" + snapshot.longString(from: item.created) + metadataSuffix
    }

    private var dateClockEligible: Bool {
        guard !isClosed, datesMayAppear, dateTimeFormat == .application, entries.count == 1,
              isViewLoaded, !view.isHiddenOrHasHiddenAncestor, presentationAllowed(), let window = view.window,
              window.isVisible, !window.isMiniaturized, window.occlusionState.contains(.visible) else { return false }
        return window.tabGroup.map { $0.selectedWindow === window } ?? true
    }

    func dateClockTick(generation: UUID) {
        guard dateClockGeneration == generation else { return }
        guard dateClockEligible else { stopDateClock(); return }
        refreshDateLabels()
    }

    private func stopDateClock() {
        dateClockGeneration = nil
        dateTimer?.invalidate()
        dateTimer = nil
    }

    func synchronizeDateClock() {
        guard dateClockEligible else { stopDateClock(); return }
        guard dateTimer == nil else { return }
        refreshDateLabels()
        let generation = UUID()
        dateClockGeneration = generation
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.dateClockTick(generation: generation) }
        }
        dateTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func viewDidAppear() {
        super.viewDidAppear()
        datesMayAppear = true
        synchronizeDateClock()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        datesMayAppear = false
        stopDateClock()
    }

    func closePresentation() {
        isClosed = true
        stopDateClock()
    }

    isolated deinit {
        dateTimer?.invalidate()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }
}
