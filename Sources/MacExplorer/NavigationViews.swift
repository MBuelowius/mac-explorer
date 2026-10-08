import AppKit
import ExplorerCore
import QuickLookUI

@MainActor
final class FolderNode: NSObject {
    let title: String
    let url: URL?
    let symbol: String
    let section: Bool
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
    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        cancelSpring?()
        super.draggingExited(sender)
    }
}

@MainActor
final class FolderTree: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate {
    let outline = FolderOutline()
    private var roots: [FolderNode] = []
    private let reader = DirectoryReader()
    var navigate: ((URL?) -> Void)?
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
        roots = [FolderNode("Home", symbol: "house"), favoriteRoot] + (cloud.children.isEmpty ? [] : [cloud]) + [locations]
        updatingSelection = true
        outline.reloadData()
        outline.expandItem(favoriteRoot)
        outline.expandItem(cloud)
        outline.expandItem(locations)
        for url in expanded { if let node = existing[url] { outline.expandItem(node) } }
        updatingSelection = false
    }

    func select(_ url: URL?) {
        guard isViewLoaded else { return }
        updatingSelection = true
        if let row = (0..<outline.numberOfRows).first(where: { (outline.item(atRow: $0) as? FolderNode)?.url == url && (outline.item(atRow: $0) as? FolderNode)?.section == false }) {
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        } else { outline.deselectAll(nil) }
        updatingSelection = false
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { (item as? FolderNode)?.children.count ?? roots.count }
    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { ((item as? FolderNode)?.children ?? roots)[index] }
    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        let node = item as! FolderNode
        return node.section || node.url != nil && (!node.loaded || !node.children.isEmpty)
    }
    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool { (item as! FolderNode).section }
    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool { !(item as! FolderNode).section }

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
            springTask = Task { [weak self] in
                do {
                    try await Task.sleep(for: .milliseconds(750))
                    guard let self, self.springNode === node else { return }
                    self.outline.expandItem(node)
                    self.navigate?(url)
                } catch is CancellationError { return }
                catch { (self?.view.window?.windowController as? ExplorerWindow)?.showError(error) }
            }
        }
        return info.draggingSourceOperationMask.contains(.move) && !NSEvent.modifierFlags.contains(.option) ? .move : .copy
    }
    func outlineView(_ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int) -> Bool {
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
        navigate?(node.url)
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let node = item as! FolderNode
        if node.section { return NSTextField(labelWithString: node.title) }
        let cell = NSTableCellView()
        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: node.symbol, accessibilityDescription: nil)
        icon.contentTintColor = .controlAccentColor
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
        guard let node = contextNode, !node.section else { return }
        menu.addItem(withTitle: "Open in New Tab", action: #selector(openNewTab(_:)), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Open in New Window", action: #selector(openNewWindow(_:)), keyEquivalent: "").target = self
        if let url = node.url {
            menu.addItem(withTitle: "Show in Finder", action: #selector(revealLocation(_:)), keyEquivalent: "").target = self
            if favorites.contains(url) { menu.addItem(withTitle: "Remove from Favorites", action: #selector(removeFavorite(_:)), keyEquivalent: "").target = self }
            if node.canEject {
                menu.addItem(.separator())
                let item = menu.addItem(withTitle: "Eject \(node.title)", action: #selector(ejectLocation(_:)), keyEquivalent: "")
                item.target = self
                item.isEnabled = !ejecting.contains(url) && !(NSApp.delegate as! ExplorerApp).isOperating
            }
        }
    }
    @objc private func openNewTab(_ sender: Any?) { (NSApp.delegate as! ExplorerApp).openLocation(contextNode?.url, tab: true) }
    @objc private func openNewWindow(_ sender: Any?) { (NSApp.delegate as! ExplorerApp).openLocation(contextNode?.url, tab: false) }
    @objc private func revealLocation(_ sender: Any?) { if let url = contextNode?.url { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
    @objc private func removeFavorite(_ sender: Any?) { if let url = contextNode?.url { (NSApp.delegate as! ExplorerApp).unpin(url) } }
    @objc private func ejectLocation(_ sender: Any?) { if let url = contextNode?.url { (NSApp.delegate as! ExplorerApp).eject(url) } }
    @objc private func ejectVolume(_ sender: LocationButton) { (NSApp.delegate as! ExplorerApp).eject(sender.url) }
}

@MainActor
final class FileInspector: NSViewController {
    private let icon = NSImageView()
    private let heading = NSTextField(wrappingLabelWithString: "Select an item")
    private let metadata = NSTextField(wrappingLabelWithString: "")
    private let preview = NSButton(title: "Quick Look", target: nil, action: #selector(ExplorerWindow.quickLook(_:)))

    override func loadView() {
        view = NSView()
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
        update([])
    }

    func update(_ entries: [FileEntry], git: GitSnapshot? = nil) {
        guard isViewLoaded else { return }
        preview.isEnabled = !entries.isEmpty
        if let item = entries.first, entries.count == 1 {
            icon.image = NSWorkspace.shared.icon(forFile: item.url.path)
            heading.stringValue = item.name
            metadata.stringValue = "\(item.kind)\n\(item.isDirectory ? "" : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))\n\nModified\n\(item.modified.formatted(date: .abbreviated, time: .shortened))\n\nCreated\n\(item.created.formatted(date: .abbreviated, time: .shortened))\n\nLocation\n\(item.url.deletingLastPathComponent().path)" + (item.isPlaceholder ? "\n\nStored in iCloud. Opening or previewing may download this item." : "")
            if !item.tags.isEmpty { metadata.stringValue += "\n\nTags\n" + item.tags.map(\.name).joined(separator: ", ") }
            if let git, item.url.isWithin(git.root) { metadata.stringValue += "\n\nGit\n\(git.branch)\n\(git.status(for: item.url))\n" + (git.message ?? "No commits yet") + (git.author.map { "\n\($0)" } ?? "") }
        } else {
            icon.image = NSImage(systemSymbolName: entries.isEmpty ? "doc" : "doc.on.doc", accessibilityDescription: nil)
            heading.stringValue = entries.isEmpty ? "Select an item" : "\(entries.count) items selected"
            metadata.stringValue = entries.isEmpty ? "Select a file or folder to see its details." : "\(entries.filter(\.isDirectory).count) folders\n\(ByteCountFormatter.string(fromByteCount: entries.filter { !$0.isDirectory }.reduce(0) { $0 + $1.size }, countStyle: .file)) in files"
        }
    }
}
