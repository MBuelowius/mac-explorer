import AppKit
import UniformTypeIdentifiers

struct PreviewFile {
    let name: String
    let modified: String
    let kind: String
    let size: String
    let type: UTType
}

let previewFiles = [
    PreviewFile(name: "Projects", modified: "Today, 10:16", kind: "Folder", size: "—", type: .folder),
    PreviewFile(name: "Receipts", modified: "Yesterday", kind: "Folder", size: "—", type: .folder),
    PreviewFile(name: "Project brief.pdf", modified: "Today, 09:42", kind: "PDF document", size: "248 KB", type: .pdf),
    PreviewFile(name: "Budget.xlsx", modified: "Yesterday", kind: "Spreadsheet", size: "86 KB", type: .spreadsheet),
    PreviewFile(name: "Meeting notes.txt", modified: "4 Oct 2026", kind: "Text document", size: "4 KB", type: .plainText),
    PreviewFile(name: "Reference.png", modified: "3 Oct 2026", kind: "PNG image", size: "1.2 MB", type: .png)
]

@MainActor
final class FolderNode: NSObject {
    let title: String
    let symbol: String
    let children: [FolderNode]
    let section: Bool

    init(_ title: String, symbol: String = "folder", children: [FolderNode] = [], section: Bool = false) {
        self.title = title
        self.symbol = symbol
        self.children = children
        self.section = section
    }
}

@MainActor
final class FolderTree: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let outline = NSOutlineView()
    let documents = FolderNode("Documents", children: [FolderNode("Projects", children: [FolderNode("Website")]), FolderNode("Receipts")])
    var roots: [FolderNode] = []

    override func loadView() {
        roots = [
            FolderNode("Home", symbol: "house"),
            FolderNode("Favorites", children: [FolderNode("Desktop", symbol: "desktopcomputer"), documents, FolderNode("Downloads", symbol: "arrow.down.circle")], section: true),
            FolderNode("Locations", children: [FolderNode("Macintosh HD", symbol: "internaldrive"), FolderNode("Archive SSD", symbol: "externaldrive")], section: true)
        ]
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
        outline.backgroundColor = .clear
        outline.setAccessibilityLabel("Folders and volumes")
        scroll.documentView = outline
        view = scroll
        outline.reloadData()
        outline.expandItem(nil, expandChildren: true)
        outline.selectRowIndexes(IndexSet(integer: outline.row(forItem: documents)), byExtendingSelection: false)
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        (item as? FolderNode)?.children.count ?? roots.count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        ((item as? FolderNode)?.children ?? roots)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        !(item as! FolderNode).children.isEmpty
    }

    func outlineView(_ outlineView: NSOutlineView, isGroupItem item: Any) -> Bool {
        (item as! FolderNode).section
    }

    func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        !(item as! FolderNode).section
    }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        let node = item as! FolderNode
        if node.section {
            return NSTextField(labelWithString: node.title)
        }
        let cell = NSTableCellView()
        let image = NSImageView()
        image.image = NSImage(systemSymbolName: node.symbol, accessibilityDescription: node.title)
        image.contentTintColor = .controlAccentColor
        let text = NSTextField(labelWithString: node.title)
        image.translatesAutoresizingMaskIntoConstraints = false
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(image)
        cell.addSubview(text)
        cell.imageView = image
        cell.textField = text
        NSLayoutConstraint.activate([
            image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 2),
            image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            image.widthAnchor.constraint(equalToConstant: 18),
            image.heightAnchor.constraint(equalToConstant: 18),
            text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 7),
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4)
        ])
        return cell
    }
}

@MainActor
final class FileTable: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    let table = NSTableView()
    let status = NSTextField(labelWithString: "6 items · 1 selected · 248 KB")
    var files = previewFiles

    override func loadView() {
        view = NSView()
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true
        table.style = .fullWidth
        table.rowSizeStyle = .medium
        table.usesAlternatingRowBackgroundColors = true
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        for (name, width) in [("Name", 290.0), ("Date Modified", 170.0), ("Kind", 135.0), ("Size", 90.0)] {
            let column = NSTableColumn(identifier: .init(name))
            column.title = name
            column.width = width
            column.minWidth = name == "Name" ? 160 : 70
            table.addTableColumn(column)
        }
        table.dataSource = self
        table.delegate = self
        table.setAccessibilityLabel("Files in Documents")
        scroll.documentView = table
        scroll.translatesAutoresizingMaskIntoConstraints = false
        status.translatesAutoresizingMaskIntoConstraints = false
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        view.addSubview(scroll)
        view.addSubview(status)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: status.topAnchor, constant: -10),
            status.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
            status.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            status.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -12)
        ])
        table.reloadData()
        table.selectRowIndexes(IndexSet(integer: 2), byExtendingSelection: false)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { files.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let file = files[row]
        let column = tableColumn!.identifier.rawValue
        let text = NSTextField(labelWithString: column == "Name" ? file.name : column == "Date Modified" ? file.modified : column == "Kind" ? file.kind : file.size)
        text.font = .systemFont(ofSize: 13)
        text.lineBreakMode = .byTruncatingMiddle
        let cell = NSTableCellView()
        text.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(text)
        cell.textField = text
        if column == "Name" {
            let image = NSImageView()
            image.image = NSWorkspace.shared.icon(for: file.type)
            image.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(image)
            cell.imageView = image
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 20),
                image.heightAnchor.constraint(equalToConstant: 20),
                text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 8)
            ])
        } else {
            text.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8).isActive = true
        }
        NSLayoutConstraint.activate([
            text.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        status.stringValue = "\(files.count) items · \(table.selectedRowIndexes.count) selected"
    }
}

@MainActor
final class AddressBar: NSView {
    let path = NSPathControl()
    let editor = NSComboBox()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let segments = [("Macintosh HD", "/", "internaldrive"), ("Users", "/Users", "folder"), ("alex", "/Users/alex", "person.crop.circle"), ("Documents", "/Users/alex/Documents", "folder")]
        path.url = URL(fileURLWithPath: "/Users/alex/Documents")
        for (item, segment) in zip(path.pathItems, segments) {
            let (title, _, symbol) = segment
            item.title = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        }
        path.pathStyle = .standard
        path.backgroundColor = .clear
        path.target = self
        path.doubleAction = #selector(editAddress)
        path.setAccessibilityLabel("Folder address")
        path.toolTip = "Folder address — Command-L to edit"
        editor.stringValue = "/Users/alex/Documents"
        editor.addItems(withObjectValues: ["/Users/alex/Documents", "~/Documents/Projects", "~/Downloads", "/Volumes/Archive SSD"])
        editor.completes = true
        editor.target = self
        editor.action = #selector(endEditing)
        editor.setAccessibilityLabel("Type a folder path")
        editor.isHidden = true
        for control in [path, editor] as [NSView] {
            control.translatesAutoresizingMaskIntoConstraints = false
            addSubview(control)
            NSLayoutConstraint.activate([
                control.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                control.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                control.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
        widthAnchor.constraint(equalToConstant: 510).isActive = true
        heightAnchor.constraint(equalToConstant: 32).isActive = true
    }

    required init?(coder: NSCoder) { fatalError("Programmatic prototype") }

    @objc func editAddress(_ sender: Any?) {
        path.isHidden = true
        editor.isHidden = false
        window!.makeFirstResponder(editor)
        editor.selectText(nil)
    }

    @objc func endEditing(_ sender: Any?) {
        editor.isHidden = true
        path.isHidden = false
        window!.makeFirstResponder(nil)
    }
}

@MainActor
final class ExplorerWindow: NSWindowController, NSToolbarDelegate, NSSearchFieldDelegate {
    let address = AddressBar(frame: .zero)
    let files = FileTable()
    let splits = NSSplitViewController()
    var inspectorItem: NSSplitViewItem!
    var primaryToolbar: NSToolbar!
    var search: NSSearchToolbarItem!

    init(title: String) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 740), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        super.init(window: window)
        window.title = title
        window.titleVisibility = .hidden
        window.toolbarStyle = .unifiedCompact
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "ExplorerChromeStudy"
        window.minSize = NSSize(width: 1140, height: 560)
        window.appearance = NSAppearance(named: .aqua)
        splits.splitView.isVertical = true
        let sidebar = NSSplitViewItem(sidebarWithViewController: FolderTree())
        sidebar.minimumThickness = 205
        sidebar.maximumThickness = 280
        sidebar.canCollapse = true
        splits.addSplitViewItem(sidebar)
        let content = NSSplitViewItem(viewController: files)
        content.minimumThickness = 600
        splits.addSplitViewItem(content)
        let inspector = NSViewController()
        inspector.view = makeInspector()
        inspectorItem = NSSplitViewItem(inspectorWithViewController: inspector)
        inspectorItem.minimumThickness = 250
        inspectorItem.maximumThickness = 320
        inspectorItem.canCollapse = true
        splits.addSplitViewItem(inspectorItem)
        window.contentViewController = splits
        primaryToolbar = NSToolbar(identifier: "ExplorerNavigation")
        primaryToolbar.delegate = self
        primaryToolbar.displayMode = .iconOnly
        primaryToolbar.allowsUserCustomization = false
        window.toolbar = primaryToolbar
        let accessory = NSTitlebarAccessoryViewController()
        accessory.layoutAttribute = .bottom
        accessory.view = makeCommands()
        window.addTitlebarAccessoryViewController(accessory)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("Programmatic prototype") }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.init("back"), .init("forward"), .init("up"), .init("refresh"), .init("address"), .flexibleSpace, .init("search")]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
        if id.rawValue == "address" {
            let item = NSToolbarItem(itemIdentifier: id)
            item.label = "Folder address"
            item.view = address
            item.isBordered = true
            return item
        }
        if id.rawValue == "search" {
            search = NSSearchToolbarItem(itemIdentifier: id)
            search.preferredWidthForSearchField = 215
            search.searchField.placeholderString = "Search Documents"
            search.searchField.delegate = self
            search.searchField.setAccessibilityLabel("Search within Documents")
            return search
        }
        let item = NSToolbarItem(itemIdentifier: id)
        let symbols = ["back": "chevron.left", "forward": "chevron.right", "up": "arrow.up", "refresh": "arrow.clockwise"]
        let labels = ["back": "Back", "forward": "Forward", "up": "Parent Folder", "refresh": "Refresh"]
        item.label = labels[id.rawValue]!
        item.image = NSImage(systemSymbolName: symbols[id.rawValue]!, accessibilityDescription: item.label)
        item.target = self
        item.action = #selector(navigationPreview)
        item.isNavigational = true
        return item
    }

    func makeCommands() -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 1240, height: 50))
        let leading = NSStackView()
        leading.orientation = .horizontal
        leading.spacing = 4
        leading.addArrangedSubview(command("New", symbol: "plus", menu: ["New Folder", "New Tab", "New Window"]))
        leading.addArrangedSubview(separator())
        for (name, symbol) in [("Cut", "scissors"), ("Copy", "doc.on.doc"), ("Paste", "doc.on.clipboard"), ("Rename", "pencil"), ("Share", "square.and.arrow.up"), ("Move to Trash", "trash")] {
            leading.addArrangedSubview(command(name, symbol: symbol))
        }
        leading.addArrangedSubview(separator())
        leading.addArrangedSubview(command("Sort", symbol: "arrow.up.arrow.down", menu: ["Name", "Date Modified", "Kind", "Size", "Folders First"]))
        leading.addArrangedSubview(command("View", symbol: "list.bullet", menu: ["Details", "Icons", "Compact Rows", "Show Hidden Files"]))
        leading.addArrangedSubview(command("More", symbol: "ellipsis", menu: ["Open With…", "Get Info", "Copy Path", "Open in Terminal"]))
        let right = NSStackView()
        right.spacing = 7
        let details = command("Details", symbol: "sidebar.right", text: true)
        details.action = #selector(toggleInspector)
        right.addArrangedSubview(details)
        let hint = NSTextField(labelWithString: "6 items")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        right.addArrangedSubview(hint)
        for stack in [leading, right] {
            stack.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(stack)
        }
        NSLayoutConstraint.activate([
            leading.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            leading.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            right.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -18),
            right.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            right.leadingAnchor.constraint(greaterThanOrEqualTo: leading.trailingAnchor, constant: 25)
        ])
        return container
    }

    func command(_ name: String, symbol: String, menu: [String] = [], text: Bool = false) -> NSButton {
        let button: NSButton
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: name)!
        if menu.isEmpty {
            button = NSButton(title: text ? name : "", image: image, target: self, action: #selector(commandPreview))
            button.imagePosition = text ? .imageLeading : .imageOnly
        } else {
            let popup = NSPopUpButton(frame: .zero, pullsDown: true)
            popup.addItem(withTitle: name == "More" ? "" : name)
            popup.item(at: 0)!.image = image
            for title in menu { popup.addItem(withTitle: title) }
            popup.target = self
            popup.action = #selector(commandPreview)
            button = popup
        }
        button.bezelStyle = .accessoryBarAction
        button.controlSize = .regular
        button.toolTip = name
        button.setAccessibilityLabel(name)
        return button
    }

    func separator() -> NSView {
        let line = NSBox()
        line.boxType = .separator
        line.widthAnchor.constraint(equalToConstant: 1).isActive = true
        line.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return line
    }

    func makeInspector() -> NSView {
        let view = NSView()
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        let heading = NSTextField(labelWithString: "Project brief.pdf")
        heading.font = .systemFont(ofSize: 15, weight: .semibold)
        let icon = NSImageView()
        icon.image = NSWorkspace.shared.icon(for: .pdf)
        icon.widthAnchor.constraint(equalToConstant: 100).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 125).isActive = true
        let caption = NSTextField(labelWithString: "PDF document · 248 KB")
        caption.textColor = .secondaryLabelColor
        let info = NSTextField(wrappingLabelWithString: "Modified\nToday, 09:42\n\nLocation\nDocuments\n\nPreview\nSpace for Quick Look")
        info.font = .systemFont(ofSize: 12)
        stack.addArrangedSubview(icon)
        stack.addArrangedSubview(heading)
        stack.addArrangedSubview(caption)
        stack.addArrangedSubview(info)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 22),
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -20)
        ])
        return view
    }

    func controlTextDidChange(_ notification: Notification) {
        let query = search.searchField.stringValue
        files.files = previewFiles.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        files.table.reloadData()
        files.status.stringValue = "\(files.files.count) matches · Documents only"
    }

    @objc func editAddress(_ sender: Any?) { address.editAddress(sender) }
    @objc func focusSearch(_ sender: Any?) { window!.makeFirstResponder(search.searchField) }
    @objc func toggleInspector(_ sender: Any?) { inspectorItem.animator().isCollapsed.toggle() }
    @objc func navigationPreview(_ sender: Any?) { files.status.stringValue = "Navigation control study · sample locations" }
    @objc func commandPreview(_ sender: Any?) { files.status.stringValue = "Command control study · file operations are not connected" }
}

@MainActor
final class PrototypeApp: NSObject, NSApplicationDelegate {
    var controllers: [ExplorerWindow] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Explorer Study", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        menu.addItem(appItem)
        let navigate = NSMenu(title: "Navigate")
        let address = navigate.addItem(withTitle: "Edit Address", action: #selector(ExplorerWindow.editAddress(_:)), keyEquivalent: "l")
        let search = navigate.addItem(withTitle: "Search Folder", action: #selector(ExplorerWindow.focusSearch(_:)), keyEquivalent: "f")
        let navigateItem = NSMenuItem(title: "Navigate", action: nil, keyEquivalent: "")
        navigateItem.submenu = navigate
        menu.addItem(navigateItem)
        NSApp.mainMenu = menu
        let documents = ExplorerWindow(title: "Documents")
        let downloads = ExplorerWindow(title: "Downloads")
        controllers = [documents, downloads]
        address.target = documents
        search.target = documents
        documents.showWindow(nil)
        documents.window!.addTabbedWindow(downloads.window!, ordered: .above)
        documents.window!.tabGroup!.selectedWindow = documents.window
        documents.window!.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        let path = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent().appendingPathComponent("window-id.txt")
        do {
            try String(documents.window!.windowNumber).write(to: path, atomically: true, encoding: .utf8)
        } catch {
            NSLog("Cannot save prototype window identifier: %@", error.localizedDescription)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = PrototypeApp()
app.delegate = delegate
app.run()
