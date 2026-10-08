import AppKit
import ExplorerCore

@MainActor
final class FileCell: NSTableCellView {
    var metadata = false
    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            textField?.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor :
                (metadata ? .secondaryLabelColor : .labelColor)
        }
    }
}

@MainActor
final class FileList: NSTableView {
    var rename: (() -> Void)?
    var preview: (() -> Void)?
    var prepareContext: ((Int) -> Void)?
    var cancelSpring: (() -> Void)?
    override func menu(for event: NSEvent) -> NSMenu? {
        prepareContext?(row(at: convert(event.locationInWindow, from: nil)))
        return super.menu(for: event)
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { cancelSpring?(); super.draggingExited(sender) }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            if event.keyCode == 36 { rename?(); return }
            if event.keyCode == 49 { preview?(); return }
        }
        super.keyDown(with: event)
    }
}

@MainActor
final class FileIcons: NSCollectionView {
    var rename: (() -> Void)?
    var preview: (() -> Void)?
    var prepareContext: ((IndexPath?) -> Void)?
    var cancelSpring: (() -> Void)?
    override func menu(for event: NSEvent) -> NSMenu? {
        prepareContext?(indexPathForItem(at: convert(event.locationInWindow, from: nil)))
        return super.menu(for: event)
    }
    override func draggingExited(_ sender: (any NSDraggingInfo)?) { cancelSpring?(); super.draggingExited(sender) }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .option, .control]).isEmpty {
            if event.keyCode == 36 { rename?(); return }
            if event.keyCode == 49 { preview?(); return }
        }
        super.keyDown(with: event)
    }
}

@MainActor
final class FileIcon: NSCollectionViewItem {
    override func loadView() {
        view = NSView()
        let icon = NSImageView()
        icon.imageScaling = .scaleProportionallyUpOrDown
        let label = NSTextField(wrappingLabelWithString: "")
        label.alignment = .center
        label.maximumNumberOfLines = 2
        label.font = .systemFont(ofSize: 12)
        for child in [icon, label] as [NSView] { child.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(child) }
        imageView = icon
        textField = label
        NSLayoutConstraint.activate([
            icon.topAnchor.constraint(equalTo: view.topAnchor, constant: 8), icon.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            icon.widthAnchor.constraint(equalToConstant: 48), icon.heightAnchor.constraint(equalToConstant: 48),
            label.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 8), label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4)
        ])
    }
    override var isSelected: Bool {
        didSet {
            textField?.backgroundColor = isSelected ? .selectedContentBackgroundColor : .clear
            textField?.textColor = isSelected ? .alternateSelectedControlTextColor : .labelColor
            textField?.drawsBackground = isSelected
        }
    }
}

@MainActor
final class FileBrowser: NSViewController, NSTableViewDataSource, NSTableViewDelegate,
    NSCollectionViewDataSource, NSCollectionViewDelegate, NSMenuDelegate {
    let table = FileList()
    let collection = FileIcons()
    let status = NSTextField(labelWithString: "Open a folder to begin")
    let message = NSTextField(wrappingLabelWithString: "")
    let activity = NSButton(title: "Activity", target: nil, action: #selector(ExplorerWindow.showActivity(_:)))
    private let tableScroll = NSScrollView()
    private let iconScroll = NSScrollView()
    let home = HomeView()
    private(set) var showingHome = false
    var entries: [FileEntry] = []
    var selectionChanged: (([FileEntry]) -> Void)?
    var open: ((FileEntry) -> Void)?
    var sortChanged: ((SortField, Bool) -> Void)?
    var receiveDrop: (([URL], URL?, NSEvent.ModifierFlags, NSDragOperation) -> Bool)?
    var springOpen: ((URL) -> Void)?
    private var springTask: Task<Void, Never>?
    private var springFolder: URL?
    private var git: GitSnapshot?
    var icons = false {
        didSet { tableScroll.isHidden = showingHome || icons; iconScroll.isHidden = showingHome || !icons; synchronizeSelection() }
    }
    private var selectedIDs: Set<String> = []
    private var updatingSelection = false
    private let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()
    var selected: [FileEntry] { showingHome ? home.selected : entries.filter { selectedIDs.contains($0.id) } }

    override func loadView() {
        view = NSView()
        table.style = .fullWidth
        table.usesAlternatingRowBackgroundColors = false
        table.allowsMultipleSelection = true
        table.autoresizingMask = [.width]
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.rowHeight = 30
        for (name, field, width) in [("Name", SortField.name, 250.0), ("Date Modified", .modified, 140.0), ("Kind", .kind, 110.0), ("Size", .size, 70.0)] {
            let column = NSTableColumn(identifier: .init(field.rawValue))
            column.title = name
            column.width = width
            column.minWidth = field == .name ? 150 : 70
            column.sortDescriptorPrototype = NSSortDescriptor(key: field.rawValue, ascending: true)
            table.addTableColumn(column)
        }
        for (title, id, width) in [("Tags", "tags", 100.0), ("Git Status", "git", 110.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = width
            column.minWidth = 70
            column.isHidden = id == "git"
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.doubleAction = #selector(openSelection)
        table.setAccessibilityLabel("Files")
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        let menu = NSMenu()
        menu.delegate = self
        table.menu = menu
        collection.menu = menu
        table.prepareContext = { [weak self] row in
            guard let self else { return }
            if row < 0 { self.table.deselectAll(nil) }
            else if !self.table.selectedRowIndexes.contains(row) { self.table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false) }
        }
        collection.prepareContext = { [weak self] index in
            guard let self else { return }
            if let index, !self.collection.selectionIndexPaths.contains(index) { self.collection.selectionIndexPaths = [index] }
            else if index == nil { self.collection.selectionIndexPaths = [] }
            self.updateIconSelection()
        }
        table.cancelSpring = { [weak self] in self?.springTask?.cancel(); self?.springFolder = nil }
        collection.cancelSpring = table.cancelSpring
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = NSSize(width: 120, height: 112)
        layout.sectionInset = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        layout.minimumInteritemSpacing = 12
        layout.minimumLineSpacing = 12
        collection.collectionViewLayout = layout
        collection.dataSource = self
        collection.delegate = self
        collection.isSelectable = true
        collection.allowsMultipleSelection = true
        collection.backgroundColors = [.textBackgroundColor]
        collection.register(FileIcon.self, forItemWithIdentifier: .init("FileIcon"))
        collection.registerForDraggedTypes([.fileURL])
        collection.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        collection.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        collection.setAccessibilityLabel("File icons")
        let doubleClick = NSClickGestureRecognizer(target: self, action: #selector(openSelection))
        doubleClick.numberOfClicksRequired = 2
        collection.addGestureRecognizer(doubleClick)
        tableScroll.documentView = table
        iconScroll.documentView = collection
        iconScroll.isHidden = true
        for scroll in [tableScroll, iconScroll] {
            scroll.hasVerticalScroller = true
            scroll.hasHorizontalScroller = scroll === tableScroll
            scroll.autohidesScrollers = true
            scroll.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(scroll)
            NSLayoutConstraint.activate([
                scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor), scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                scroll.topAnchor.constraint(equalTo: view.topAnchor), scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -38)
            ])
        }
        addChild(home)
        home.view.translatesAutoresizingMaskIntoConstraints = false
        home.view.isHidden = true
        view.addSubview(home.view)
        NSLayoutConstraint.activate([
            home.view.leadingAnchor.constraint(equalTo: view.leadingAnchor), home.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            home.view.topAnchor.constraint(equalTo: view.topAnchor), home.view.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -38)
        ])
        home.open = { [weak self] in self?.open?($0) }
        home.selectionChanged = { [weak self] in self?.selectionChanged?($0) }
        message.alignment = .center
        message.textColor = .secondaryLabelColor
        message.font = .systemFont(ofSize: 14)
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingMiddle
        activity.bezelStyle = .accessoryBarAction
        for child in [status, message, activity] as [NSView] { child.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(child) }
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16), status.centerYAnchor.constraint(equalTo: activity.centerYAnchor),
            status.trailingAnchor.constraint(lessThanOrEqualTo: activity.leadingAnchor, constant: -12),
            activity.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12), activity.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8),
            message.centerXAnchor.constraint(equalTo: view.centerXAnchor), message.centerYAnchor.constraint(equalTo: tableScroll.centerYAnchor),
            message.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -48)
        ])
    }

    func display(_ entries: [FileEntry], message text: String = "") {
        showingHome = false
        home.view.isHidden = true
        tableScroll.isHidden = icons
        iconScroll.isHidden = !icons
        updatingSelection = true
        self.entries = entries
        selectedIDs.formIntersection(Set(entries.map(\.id)))
        table.reloadData()
        collection.reloadData()
        synchronizeSelection()
        updatingSelection = false
        message.stringValue = text
        message.isHidden = text.isEmpty
        selectionChanged?(selected)
    }
    func updateGit(_ snapshot: GitSnapshot?) {
        let changed = git?.root != snapshot?.root || git?.changes != snapshot?.changes
        git = snapshot
        guard isViewLoaded else { return }
        table.tableColumn(withIdentifier: .init("git"))?.isHidden = snapshot == nil
        if changed, !showingHome {
            if let column = table.tableColumns.firstIndex(where: { $0.identifier.rawValue == "git" }) { table.reloadData(forRowIndexes: IndexSet(entries.indices), columnIndexes: IndexSet(integer: column)) }
            collection.reloadData()
            synchronizeSelection()
        }
    }
    func refreshLabels(application: ExplorerApp) {
        guard isViewLoaded else { return }
        table.reloadData()
        collection.reloadData()
        synchronizeSelection()
        home.refreshLabels()
    }

    func displayHome(application: ExplorerApp) {
        showingHome = true
        entries = []
        selectedIDs = []
        tableScroll.isHidden = true
        iconScroll.isHidden = true
        message.isHidden = true
        home.view.isHidden = false
        home.update(application: application)
    }

    func select(urls: [URL]) {
        selectedIDs = Set(entries.filter { urls.contains($0.url) }.map(\.id))
        synchronizeSelection()
        selectionChanged?(selected)
    }

    private func synchronizeSelection() {
        let indexes = IndexSet(entries.indices.filter { selectedIDs.contains(entries[$0].id) })
        table.selectRowIndexes(indexes, byExtendingSelection: false)
        collection.selectionIndexPaths = Set(indexes.map { IndexPath(item: $0, section: 0) })
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let controller = view.window?.windowController as? ExplorerWindow else { return }
        let contents = controller.fileContextMenu()
        menu.removeAllItems()
        for item in contents.items { contents.removeItem(item); menu.addItem(item) }
    }
    @objc private func openSelection(_ sender: Any?) { if let first = selected.first { open?(first) } }
    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let entry = entries[row]
        let field = column!.identifier.rawValue
        let text: String
        switch field {
        case "name": text = entry.displayName(hidingExtension: UserDefaults.standard.bool(forKey: "hideExtensions"))
        case "modified": text = dateFormatter.string(from: entry.modified)
        case "kind": text = entry.kind
        case "tags": text = entry.tags.map(\.name).joined(separator: ", ")
        case "git": text = git?.status(for: entry.url) ?? ""
        default: text = entry.isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)
        }
        let cell = FileCell()
        cell.metadata = field != "name"
        let label = NSTextField(labelWithString: text)
        label.lineBreakMode = .byTruncatingMiddle
        label.font = .systemFont(ofSize: 13)
        if field != "name" { label.textColor = .secondaryLabelColor; label.font = .systemFont(ofSize: 12) }
        if field == "size" { label.alignment = .right }
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        cell.toolTip = field == "name" ? entry.name : text
        if field == "name" {
            let image = NSImageView()
            image.image = NSWorkspace.shared.icon(forFile: entry.url.path)
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(image)
            cell.imageView = image
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8), image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 20), image.heightAnchor.constraint(equalToConstant: 20),
                label.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 8)
            ])
        } else { label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8).isActive = true }
        NSLayoutConstraint.activate([label.centerYAnchor.constraint(equalTo: cell.centerYAnchor), label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8)])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !icons, !updatingSelection else { return }
        selectedIDs = Set(table.selectedRowIndexes.map { entries[$0].id })
        selectionChanged?(selected)
    }
    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        if let descriptor = table.sortDescriptors.first, let field = SortField(rawValue: descriptor.key ?? "") { sortChanged?(field, descriptor.ascending) }
    }
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> NSPasteboardWriting? { entries[row].url as NSURL }
    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int, proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        if row >= 0, row < entries.count, entries[row].canBrowse { tableView.setDropRow(row, dropOperation: .on); springLoad(entries[row].url) }
        else { tableView.setDropRow(-1, dropOperation: .on); springLoad(nil) }
        return info.draggingSourceOperationMask.contains(.move) && !NSEvent.modifierFlags.contains(.option) ? .move : .copy
    }
    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        springLoad(nil)
        guard let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        let target = row >= 0 && row < entries.count && entries[row].canBrowse ? entries[row].url : nil
        return receiveDrop?(urls, target, NSEvent.modifierFlags, info.draggingSourceOperationMask) ?? false
    }

    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int { entries.count }
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(withIdentifier: .init("FileIcon"), for: indexPath)
        let entry = entries[indexPath.item]
        item.textField?.stringValue = entry.displayName(hidingExtension: UserDefaults.standard.bool(forKey: "hideExtensions"))
        item.imageView?.image = NSWorkspace.shared.icon(forFile: entry.url.path)
        item.view.setAccessibilityLabel(entry.displayName(hidingExtension: UserDefaults.standard.bool(forKey: "hideExtensions")))
        item.view.toolTip = ([entry.name] + entry.tags.map(\.name) + [git?.status(for: entry.url) ?? ""]).filter { !$0.isEmpty }.joined(separator: "\n")
        return item
    }
    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) { updateIconSelection() }
    func collectionView(_ collectionView: NSCollectionView, didDeselectItemsAt indexPaths: Set<IndexPath>) { updateIconSelection() }
    private func updateIconSelection() {
        guard icons, !updatingSelection else { return }
        selectedIDs = Set(collection.selectionIndexPaths.map { entries[$0.item].id })
        selectionChanged?(selected)
    }
    func collectionView(_ collectionView: NSCollectionView, pasteboardWriterForItemAt indexPath: IndexPath) -> (any NSPasteboardWriting)? {
        entries[indexPath.item].url as NSURL
    }
    func collectionView(_ collectionView: NSCollectionView, validateDrop draggingInfo: any NSDraggingInfo,
                        proposedIndexPath: AutoreleasingUnsafeMutablePointer<NSIndexPath>, dropOperation: UnsafeMutablePointer<NSCollectionView.DropOperation>) -> NSDragOperation {
        let index = proposedIndexPath.pointee.item
        if index >= 0, index < entries.count, entries[index].canBrowse { dropOperation.pointee = .on; springLoad(entries[index].url) }
        else { dropOperation.pointee = .before; springLoad(nil) }
        return draggingInfo.draggingSourceOperationMask.contains(.move) && !NSEvent.modifierFlags.contains(.option) ? .move : .copy
    }
    func collectionView(_ collectionView: NSCollectionView, acceptDrop draggingInfo: any NSDraggingInfo, indexPath: IndexPath, dropOperation: NSCollectionView.DropOperation) -> Bool {
        springLoad(nil)
        guard let urls = draggingInfo.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        let target = dropOperation == .on && indexPath.item < entries.count && entries[indexPath.item].canBrowse ? entries[indexPath.item].url : nil
        return receiveDrop?(urls, target, NSEvent.modifierFlags, draggingInfo.draggingSourceOperationMask) ?? false
    }
    private func springLoad(_ folder: URL?) {
        guard springFolder != folder else { return }
        springTask?.cancel()
        springFolder = folder
        guard let folder else { return }
        springTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(750))
                guard let self, self.springFolder == folder else { return }
                self.springOpen?(folder)
            } catch is CancellationError { return }
            catch { (self?.view.window?.windowController as? ExplorerWindow)?.showError(error) }
        }
    }
}
