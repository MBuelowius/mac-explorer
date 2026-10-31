import AppKit
import ExplorerCore

@MainActor
private final class PathBackground: NSView {
    var edit: (() -> Void)?
    override var mouseDownCanMoveWindow: Bool { false }
    override func mouseDown(with event: NSEvent) { edit?() }
}

enum BreadcrumbActivation: Equatable {
    case currentPane
    case newTab

    init(event: NSEvent?) {
        guard let event else { self = .currentPane; return }
        switch event.type {
        case .leftMouseDown, .leftMouseUp:
            self = event.modifierFlags.contains(.command) ? .newTab : .currentPane
        case .otherMouseUp where event.buttonNumber == 2:
            self = .newTab
        default:
            self = .currentPane
        }
    }
}

@MainActor
final class BreadcrumbButton: NSButton {
    var url: URL!
    private(set) var activation = BreadcrumbActivation.currentPane
    private var middlePressed = false

    override func mouseDown(with event: NSEvent) {
        activation = BreadcrumbActivation(event: event)
        defer { activation = .currentPane }
        super.mouseDown(with: event)
    }

    override func otherMouseDown(with event: NSEvent) {
        guard event.buttonNumber == 2 else { super.otherMouseDown(with: event); return }
        middlePressed = isEnabled && bounds.contains(convert(event.locationInWindow, from: nil))
        highlight(middlePressed)
    }

    override func otherMouseDragged(with event: NSEvent) {
        guard event.buttonNumber == 2 else { super.otherMouseDragged(with: event); return }
        highlight(middlePressed && bounds.contains(convert(event.locationInWindow, from: nil)))
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2 else { super.otherMouseUp(with: event); return }
        let shouldActivate = middlePressed && isEnabled && bounds.contains(convert(event.locationInWindow, from: nil))
        middlePressed = false
        highlight(false)
        guard shouldActivate else { return }
        activation = .newTab
        defer { activation = .currentPane }
        _ = sendAction(action, to: target)
    }
}

@MainActor
final class AddressBar: NSView, NSComboBoxDelegate, NSMenuDelegate {
    let editor = NSComboBox()
    private let scroll = NSScrollView()
    private let document = PathBackground()
    private let crumbs = NSStackView()
    private let parents = NSPopUpButton(frame: .zero, pullsDown: true)
    private let path = PathBackground()
    private let back = NSButton(image: NSImage(systemSymbolName: "arrow.left", accessibilityDescription: "Back")!, target: nil, action: #selector(ExplorerWindow.goBack(_:)))
    private let forward = NSButton(image: NSImage(systemSymbolName: "arrow.right", accessibilityDescription: "Forward")!, target: nil, action: #selector(ExplorerWindow.goForward(_:)))
    private let up = NSButton(image: NSImage(systemSymbolName: "arrow.up", accessibilityDescription: "Parent Folder")!, target: nil, action: #selector(ExplorerWindow.goUp(_:)))
    private let refresh = NSButton(image: NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Refresh")!, target: nil, action: #selector(ExplorerWindow.refresh(_:)))
    private let navigationControl = NSSegmentedControl()
    private var usesFolderHome = false
    private var navigationHistory = NavigationHistory()
    private let backHistoryMenu = NSMenu(title: "Back History")
    private let forwardHistoryMenu = NSMenu(title: "Forward History")
    private let backCommandMenu = NSMenu(title: "Back History")
    private let forwardCommandMenu = NSMenu(title: "Forward History")
    private var commandHistory: NavigationHistory?
    private struct HistoryJump {
        let snapshot: NavigationHistory
        let direction: NavigationHistory.Direction
        let distance: Int
    }
    private var repositoryMenu: NSMenu?
    private let locations = NSPopUpButton(frame: .zero, pullsDown: true)
    private let editButton = NSButton(image: NSImage(systemSymbolName: "pencil", accessibilityDescription: "Edit folder path")!, target: nil, action: nil)
    private let reader = DirectoryReader()
    lazy var readFolders: @Sendable (URL, Bool) async throws -> [URL] = { [reader] url, showHidden in
        try await reader.childFolders(in: url, showHidden: showHidden)
    }
    private var completionTask: Task<Void, Never>?
    private var submissionTask: Task<Void, Never>?
    private(set) var folderTasks: [URL: Task<Void, Never>] = [:]
    private var childFolders: [URL: [URL]] = [:]
    private var folderErrors: [URL: String] = [:]
    private var menus: [URL: NSMenu] = [:]
    private var segments: [(URL, NSView, CGFloat)] = []
    private var currentTitleLimit: NSLayoutConstraint?
    private var collapsedCount = -1
    private var laidOutWidth: CGFloat = -1
    private weak var previousResponder: NSView?
    var search: ((String) -> Void)?
    private var selectedSuggestion = -1
    var navigate: ((URL) -> Void)?
    var openInNewTab: (URL) -> Void = { url in
        (NSApp.delegate as! ExplorerApp).openLocation(url, tab: true)
    }
    var jumpHistory: ((NavigationHistory, NavigationHistory.Direction, Int) -> Void)?
    var invalid: ((Error) -> Void)?
    private(set) var scopedTag: ScopedTagLocation?

    func display(_ location: NavigationHistory.Location) {
        cancelPendingWork()
        scopedTag = location.scopedTag
        current = location.url
        childFolders = [:]
        folderErrors = [:]
        rebuildBreadcrumbs()
        finish()
    }
    var current: URL? {
        didSet {
            if current != nil { scopedTag = nil }
            if oldValue?.path != current?.path {
                cancelPendingWork()
                childFolders = [:]
                folderErrors = [:]
                rebuildBreadcrumbs()
            }
            if editor.isHidden { editor.stringValue = current?.path ?? "" }
        }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        let navigation = navigationControl
        navigation.segmentCount = 4
        navigation.trackingMode = .momentary
        navigation.segmentStyle = .automatic
        navigation.controlSize = .regular
        navigation.target = self
        navigation.action = #selector(navigateSegment(_:))
        navigation.setMenu(backHistoryMenu, forSegment: 0)
        navigation.setMenu(forwardHistoryMenu, forSegment: 1)
        for (index, button) in [back, forward, up, refresh].enumerated() {
            navigation.setImage(button.image?.withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)), forSegment: index)
            navigation.setWidth(30, forSegment: index)
            navigation.setToolTip(["Back — hold for history", "Forward — hold for history", "Parent Folder", "Refresh"][index], forSegment: index)
        }
        navigation.setContentHuggingPriority(.required, for: .horizontal)
        path.edit = { [weak self] in self?.edit(nil) }
        document.edit = path.edit
        let surface = NSView()
        let pathGlass = ChromeGlassBackdrop()
        pathGlass.autoresizingMask = [.width, .height]
        surface.addSubview(pathGlass)
        surface.addSubview(path)
        let navigationSurface = NSView()
        navigationSurface.addSubview(navigation)
        locations.bezelStyle = .accessoryBarAction
        locations.isBordered = false
        locations.showsBorderOnlyWhileMouseInside = true
        locations.controlSize = .small
        locations.setAccessibilityLabel("Choose a location or parent folder")
        locations.toolTip = "Quick Access, cloud drives, mounted drives, and parent folders"
        let locationMenu = NSMenu()
        locationMenu.delegate = self
        locations.menu = locationMenu
        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.documentView = document
        crumbs.spacing = 1
        crumbs.alignment = .centerY
        crumbs.distribution = .fill
        // Let the visible crumbs determine the stack width, including during zero-width setup.
        crumbs.translatesAutoresizingMaskIntoConstraints = false
        parents.bezelStyle = .accessoryBarAction
        parents.isBordered = false
        parents.showsBorderOnlyWhileMouseInside = true
        parents.controlSize = .small
        (parents.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        parents.widthAnchor.constraint(equalToConstant: 28).isActive = true
        parents.heightAnchor.constraint(equalToConstant: 28).isActive = true
        parents.setAccessibilityLabel("Hidden parent folders")
        parents.toolTip = "Show parent folders hidden by the window width"
        document.addSubview(crumbs)
        editButton.bezelStyle = .accessoryBarAction
        editButton.isBordered = false
        editButton.showsBorderOnlyWhileMouseInside = true
        editButton.controlSize = .small
        editButton.target = self
        editButton.action = #selector(edit(_:))
        editButton.toolTip = "Edit path — Command-L"
        editButton.setAccessibilityLabel("Edit folder path")
        editButton.isHidden = true
        editor.delegate = self
        editor.target = self
        editor.action = #selector(submit(_:))
        editor.completes = false
        editor.isBezeled = true
        editor.bezelStyle = .squareBezel
        editor.focusRingType = .default
        editor.drawsBackground = true
        editor.numberOfVisibleItems = 12
        editor.isHidden = true
        editor.setAccessibilityLabel("Folder path or ? search query")
        editor.placeholderString = "Folder path or ? search query"
        editor.toolTip = "Relative paths, file:// URLs, Home, or volume names. Use ? query to search."
        for child in [locations, scroll, editButton, editor] as [NSView] {
            child.translatesAutoresizingMaskIntoConstraints = false
            path.addSubview(child)
        }
        for child in [navigation, surface] { child.translatesAutoresizingMaskIntoConstraints = false }
        path.translatesAutoresizingMaskIntoConstraints = false
        navigationSurface.translatesAutoresizingMaskIntoConstraints = false
        let row = NSStackView(views: [navigationSurface, surface])
        row.spacing = 6
        row.alignment = .centerY
        row.distribution = .fill
        surface.setContentHuggingPriority(.init(1), for: .horizontal)
        surface.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        let rowTrailing = row.trailingAnchor.constraint(equalTo: trailingAnchor)
        rowTrailing.priority = .init(999)
        let preferredPathWidth = surface.widthAnchor.constraint(greaterThanOrEqualToConstant: 190)
        preferredPathWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor), rowTrailing, row.centerYAnchor.constraint(equalTo: centerYAnchor),
            surface.heightAnchor.constraint(equalToConstant: 32),
            preferredPathWidth,
            navigationSurface.heightAnchor.constraint(equalToConstant: 32),
            navigation.leadingAnchor.constraint(equalTo: navigationSurface.leadingAnchor, constant: 4),
            navigation.trailingAnchor.constraint(equalTo: navigationSurface.trailingAnchor, constant: -4),
            navigation.centerYAnchor.constraint(equalTo: navigationSurface.centerYAnchor),
            path.leadingAnchor.constraint(equalTo: surface.leadingAnchor), path.trailingAnchor.constraint(equalTo: surface.trailingAnchor), path.topAnchor.constraint(equalTo: surface.topAnchor), path.bottomAnchor.constraint(equalTo: surface.bottomAnchor),
            locations.leadingAnchor.constraint(equalTo: path.leadingAnchor, constant: 4), locations.centerYAnchor.constraint(equalTo: path.centerYAnchor),
            locations.widthAnchor.constraint(equalToConstant: 32),
            locations.heightAnchor.constraint(equalToConstant: 28),
            scroll.leadingAnchor.constraint(equalTo: locations.trailingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: path.trailingAnchor, constant: -4),
            scroll.topAnchor.constraint(equalTo: path.topAnchor), scroll.bottomAnchor.constraint(equalTo: path.bottomAnchor),
            crumbs.leadingAnchor.constraint(equalTo: document.leadingAnchor), crumbs.topAnchor.constraint(equalTo: document.topAnchor),
            crumbs.heightAnchor.constraint(equalToConstant: 32),
            editButton.trailingAnchor.constraint(equalTo: path.trailingAnchor, constant: -4), editButton.centerYAnchor.constraint(equalTo: path.centerYAnchor),
            editButton.widthAnchor.constraint(equalToConstant: 28), editButton.heightAnchor.constraint(equalToConstant: 28),
            editor.leadingAnchor.constraint(equalTo: path.leadingAnchor, constant: 4), editor.trailingAnchor.constraint(equalTo: editButton.leadingAnchor, constant: -6),
            editor.centerYAnchor.constraint(equalTo: path.centerYAnchor), heightAnchor.constraint(equalToConstant: 32)
        ])
        rebuildBreadcrumbs()
    }
    required init?(coder: NSCoder) { fatalError("Programmatic view") }

    func cancelPendingWork() {
        completionTask?.cancel()
        completionTask = nil
        submissionTask?.cancel()
        submissionTask = nil
        folderTasks.values.forEach { $0.cancel() }
        folderTasks = [:]
    }

    override func layout() {
        super.layout()
        let available = scroll.contentSize.width
        guard abs(available - laidOutWidth) > 0.5 else { return }
        laidOutWidth = available
        if let last = segments.last { currentTitleLimit?.constant = min(last.2 - 24, max(24, available - 56)) }
        let widths = segments.enumerated().map { index, segment in index == segments.count - 1 ? (currentTitleLimit?.constant ?? segment.2 - 24) + 24 : segment.2 }
        var width = widths.reduce(CGFloat.zero) { $0 + $1 + crumbs.spacing }
        var hidden = 0
        while width > available, hidden < segments.count - 1 {
            width -= widths[hidden] + crumbs.spacing
            if hidden == 0 { width += 28 + crumbs.spacing }
            hidden += 1
        }
        for (index, segment) in segments.enumerated() where segment.1.isHidden != (index < hidden) { segment.1.isHidden = index < hidden }
        if parents.isHidden != (hidden == 0) { parents.isHidden = hidden == 0 }
        if collapsedCount != hidden {
            collapsedCount = hidden
            let menu = NSMenu(title: "Parent Folders")
            let label = NSMenuItem(title: "", action: nil, keyEquivalent: "")
            label.image = NSImage(systemSymbolName: "ellipsis", accessibilityDescription: nil)
            menu.addItem(label)
            for segment in segments.prefix(hidden).reversed() {
                addBreadcrumbItem(application.locationTitle(for: segment.0), url: segment.0, to: menu)
            }
            parents.menu = menu
        }
        if segments.isEmpty { width = 60 }
        let documentFrame = NSRect(x: 0, y: 0, width: max(width, available), height: 32)
        if document.frame != documentFrame { document.frame = documentFrame }
        if scroll.contentView.bounds.origin != .zero {
            scroll.contentView.scroll(to: .zero)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    private var application: ExplorerApp { NSApp.delegate as! ExplorerApp }
    private func rebuildBreadcrumbs() {
        for view in crumbs.arrangedSubviews { crumbs.removeArrangedSubview(view); view.removeFromSuperview() }
        menus = [:]
        segments = []
        currentTitleLimit = nil
        collapsedCount = -1
        laidOutWidth = -1
        parents.isHidden = true
        crumbs.addArrangedSubview(parents)
        if let scope = scopedTag {
            let label = NSTextField(labelWithString: scope.title)
            label.toolTip = scope.scopeDescription
            label.setAccessibilityLabel(scope.scopeDescription)
            crumbs.addArrangedSubview(label)
        } else if let current {
            for url in NavigationHistory.ancestors(of: current) {
                let title = application.locationTitle(for: url)
                let name = BreadcrumbButton(title: title, target: self, action: #selector(openCrumb(_:)))
                name.url = url
                name.bezelStyle = .accessoryBarAction
                name.isBordered = false
                name.showsBorderOnlyWhileMouseInside = true
                name.controlSize = .small
                name.font = .systemFont(ofSize: 12, weight: url == current ? .semibold : .regular)
                name.lineBreakMode = .byTruncatingMiddle
                name.toolTip = "Open \(url.path)"
                name.setAccessibilityLabel("Open \(title)")
                let titleWidth = min(180, max(32, (title as NSString).size(withAttributes: [.font: name.font!]).width + 16))
                let titleLimit = name.widthAnchor.constraint(equalToConstant: titleWidth)
                titleLimit.isActive = true
                name.heightAnchor.constraint(equalToConstant: 28).isActive = true
                if url == current { currentTitleLimit = titleLimit }
                let button = NSPopUpButton(frame: .zero, pullsDown: true)
                button.bezelStyle = .accessoryBarAction
                button.isBordered = false
                button.showsBorderOnlyWhileMouseInside = true
                button.controlSize = .small
                (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
                button.setAccessibilityLabel("Subfolders of \(title)")
                button.toolTip = url.path
                let menu = NSMenu(title: application.locationTitle(for: url))
                menu.autoenablesItems = false
                menu.delegate = self
                let label = NSMenuItem(title: "", action: nil, keyEquivalent: "")
                label.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
                label.representedObject = url
                menu.addItem(label)
                button.menu = menu
                menus[url] = menu
                let segment = NSStackView(views: [name, button])
                segment.spacing = 0
                segment.distribution = .fill
                crumbs.addArrangedSubview(segment)
                segments.append((url, segment, titleWidth + 24))
                button.widthAnchor.constraint(equalToConstant: 24).isActive = true
                button.heightAnchor.constraint(equalToConstant: 28).isActive = true
                fill(menu, folder: url)
            }
            loadFolders(current)
            loadFolders(current.deletingLastPathComponent())
        } else {
            let home = NSButton(title: "Home", target: nil, action: #selector(ExplorerWindow.goHome(_:)))
            home.bezelStyle = .accessoryBarAction
            home.isBordered = false
            home.showsBorderOnlyWhileMouseInside = true
            home.controlSize = .small
            home.font = .systemFont(ofSize: 12)
            home.heightAnchor.constraint(equalToConstant: 28).isActive = true
            home.widthAnchor.constraint(equalToConstant: 60).isActive = true
            home.setAccessibilityLabel("Home")
            crumbs.addArrangedSubview(home)
        }
        needsLayout = true
        layoutSubtreeIfNeeded()
        if let last = crumbs.arrangedSubviews.last { last.scrollToVisible(last.bounds) }
        fillLocations()
    }

    @objc private func navigateSegment(_ sender: NSSegmentedControl) {
        let buttons = [back, forward, up, refresh]
        guard buttons.indices.contains(sender.selectedSegment) else { return }
        let button = buttons[sender.selectedSegment]
        NSApp.sendAction(button.action!, to: button.target, from: sender)
    }

    func setNavigationTarget(_ target: AnyObject, back backAction: Selector, forward forwardAction: Selector, up upAction: Selector, refresh refreshAction: Selector, homeFolder: Bool = false) {
        usesFolderHome = homeFolder
        back.target = target; back.action = backAction
        forward.target = target; forward.action = forwardAction
        up.target = target; up.action = upAction
        refresh.target = target; refresh.action = refreshAction
    }

    func updateNavigation(_ navigation: NavigationHistory) {
        let changed = navigationHistory != navigation || backHistoryMenu.items.isEmpty
        navigationHistory = navigation
        if changed {
            fillHistory(backHistoryMenu, direction: .back)
            fillHistory(forwardHistoryMenu, direction: .forward)
        }
        back.isEnabled = navigation.canGoBack
        forward.isEnabled = navigation.canGoForward
        up.isEnabled = navigation.current != nil && navigation.current!.path != "/"
        for (index, button) in [back, forward, up].enumerated() {
            navigationControl.setEnabled(button.isEnabled, forSegment: index)
        }
    }

    func historyMenu(in direction: NavigationHistory.Direction) -> NSMenu {
        if commandHistory != navigationHistory {
            fillHistory(backCommandMenu, direction: .back)
            fillHistory(forwardCommandMenu, direction: .forward)
            commandHistory = navigationHistory
        }
        return direction == .back ? backCommandMenu : forwardCommandMenu
    }

    private func fillHistory(_ menu: NSMenu, direction: NavigationHistory.Direction) {
        menu.removeAllItems()
        let snapshot = navigationHistory
        for entry in snapshot.entries(in: direction) {
            let title: String
            let symbol: String
            switch entry.location {
            case .home: title = "Home"; symbol = "house"
            case .folder(let url): title = application.locationTitle(for: url); symbol = "folder"
            case .scopedTag(let scope): title = scope.title; symbol = "tag"
            }
            let item = NSMenuItem(title: title, action: #selector(chooseHistory(_:)), keyEquivalent: "")
            item.target = self
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            item.toolTip = entry.location.scopedTag?.scopeDescription ?? entry.location.url?.path ?? "Home"
            item.representedObject = HistoryJump(snapshot: snapshot, direction: direction, distance: entry.distance)
            menu.addItem(item)
        }
        if menu.items.isEmpty {
            let empty = NSMenuItem(title: direction == .back ? "No Back History" : "No Forward History", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
    }

    @objc private func chooseHistory(_ sender: NSMenuItem) {
        guard let jump = sender.representedObject as? HistoryJump, jump.snapshot == navigationHistory else { return }
        jumpHistory?(jump.snapshot, jump.direction, jump.distance)
    }

    func updateGit(_ snapshot: GitSnapshot?, error: String? = nil) {
        guard snapshot != nil || error != nil else { repositoryMenu = nil; return }
        let menu = NSMenu()
        menu.title = snapshot.map { "Git: \($0.branch)" } ?? "Git unavailable"
        if let snapshot {
            for text in ["Branch: \(snapshot.branch)", "\(snapshot.changes.count) changed paths", snapshot.message ?? "No commits yet", snapshot.author.map { "Author: \($0)" }, snapshot.committed.map { $0.formatted(date: .abbreviated, time: .shortened) }].compactMap({ $0 }) {
                let info = NSMenuItem(title: text, action: nil, keyEquivalent: "")
                info.isEnabled = false
                menu.addItem(info)
            }
            menu.addItem(.separator())
            menu.addItem(item("Open Repository Root", url: snapshot.root))
        } else if let error {
            let info = NSMenuItem(title: error, action: nil, keyEquivalent: "")
            info.isEnabled = false
            menu.addItem(info)
        }
        menu.addItem(withTitle: "Refresh Git Status", action: #selector(ExplorerWindow.refreshGit(_:)), keyEquivalent: "")
        repositoryMenu = menu
    }

    private func item(_ title: String, url: URL) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: #selector(chooseFolder(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = url
        let image = NSWorkspace.shared.icon(forFile: url.path).copy() as! NSImage
        image.size = NSSize(width: 16, height: 16)
        item.image = image
        return item
    }
    @discardableResult
    private func addBreadcrumbItem(_ title: String, url: URL, to menu: NSMenu) -> NSMenuItem {
        let folder = item(title, url: url)
        folder.action = #selector(chooseBreadcrumb(_:))
        folder.keyEquivalentModifierMask = []
        menu.addItem(folder)
        let tab = item("Open \(application.locationTitle(for: url)) in New Tab", url: url)
        tab.action = #selector(chooseBreadcrumbInNewTab(_:))
        tab.isAlternate = true
        tab.keyEquivalentModifierMask = .command
        menu.addItem(tab)
        return folder
    }
    private func fill(_ menu: NSMenu, folder: URL) {
        while menu.items.count > 1 { menu.removeItem(at: 1) }
        addBreadcrumbItem("Open \(application.locationTitle(for: folder))", url: folder, to: menu)
        menu.addItem(.separator())
        if let error = folderErrors[folder] {
            let unavailable = NSMenuItem(title: "Cannot read folders: \(error)", action: nil, keyEquivalent: "")
            unavailable.isEnabled = false
            menu.addItem(unavailable)
        } else if let folders = childFolders[folder] {
            if folders.isEmpty {
                let empty = NSMenuItem(title: "No subfolders", action: nil, keyEquivalent: "")
                empty.isEnabled = false
                menu.addItem(empty)
            }
            for url in folders {
                let child = addBreadcrumbItem(application.locationTitle(for: url), url: url, to: menu)
                if current?.isWithin(url) == true { child.state = .on }
            }
        } else {
            let loading = NSMenuItem(title: "Loading folders…", action: nil, keyEquivalent: "")
            loading.isEnabled = false
            menu.addItem(loading)
        }
    }
    private func loadFolders(_ url: URL) {
        guard folderTasks[url] == nil else { return }
        let showHidden = (window?.windowController as? ExplorerWindow)?.options.showHidden ?? false
        folderTasks[url] = Task { [weak self, readFolders] in
            do {
                let folders = try await readFolders(url, showHidden)
                guard !Task.isCancelled, let self else { return }
                self.childFolders[url] = folders
                self.folderErrors[url] = nil
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.folderErrors[url] = error.localizedDescription
            }
            guard let self else { return }
            self.folderTasks[url] = nil
            if let menu = self.menus[url] { self.fill(menu, folder: url) }
        }
    }
    private func fillLocations() {
        let menu = locations.menu!
        menu.removeAllItems()
        let label = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        label.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
        menu.addItem(label)
        let home = NSMenuItem(title: "Home", action: #selector(ExplorerWindow.goHome(_:)), keyEquivalent: "")
        if usesFolderHome {
            menu.addItem(item("Home Folder", url: FileManager.default.homeDirectoryForCurrentUser))
        } else {
            menu.addItem(home)
        }
        menu.addItem(.separator())
        let quickAccess = NSMenuItem.sectionHeader(title: "Quick Access")
        menu.addItem(quickAccess)
        let recent = NSMenuItem(title: "Recent Folders", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu(title: "Recent Folders")
        for url in application.recentFolders { recentMenu.addItem(item(application.locationTitle(for: url), url: url)) }
        recent.submenu = recentMenu
        recent.isEnabled = !recentMenu.items.isEmpty
        menu.addItem(recent)
        if let repositoryMenu {
            let repository = NSMenuItem(title: repositoryMenu.title, action: nil, keyEquivalent: "")
            repository.image = NSImage(systemSymbolName: "arrow.triangle.branch", accessibilityDescription: nil)
            repository.submenu = repositoryMenu
            menu.addItem(repository)
        }
        let application = NSApp.delegate as! ExplorerApp
        for url in application.favorites { menu.addItem(item(application.locationTitle(for: url), url: url)) }
        if !application.cloudDrives.isEmpty {
            menu.addItem(.separator())
            menu.addItem(.sectionHeader(title: "Cloud Drives"))
            for drive in application.cloudDrives { menu.addItem(item(drive.title, url: drive.url)) }
        }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "Drives"))
        for volume in application.volumes { menu.addItem(item(volume.title, url: volume.url)) }
        if let current {
            menu.addItem(.separator())
            for url in NavigationHistory.ancestors(of: current).reversed() { menu.addItem(item(application.locationTitle(for: url), url: url)) }
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Open Folder…", action: #selector(ExplorerWindow.openFolder(_:)), keyEquivalent: "")
        menu.addItem(withTitle: "Edit Path…", action: #selector(edit(_:)), keyEquivalent: "").target = self
    }
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === locations.menu { fillLocations(); return }
        guard let url = menu.items.first?.representedObject as? URL, menus[url] === menu else { return }
        fill(menu, folder: url)
        loadFolders(url)
    }
    @objc private func chooseFolder(_ sender: NSMenuItem) { if let url = sender.representedObject as? URL { navigate?(url) } }
    @objc private func chooseBreadcrumb(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL {
            openBreadcrumb(url, activation: .currentPane)
        }
    }
    @objc private func chooseBreadcrumbInNewTab(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL {
            openBreadcrumb(url, activation: .newTab)
        }
    }
    @objc private func openCrumb(_ sender: BreadcrumbButton) {
        openBreadcrumb(sender.url, activation: sender.activation)
    }
    func openBreadcrumb(_ url: URL, activation: BreadcrumbActivation) {
        guard scopedTag == nil else { return }
        guard url.standardizedFileURL.path != current?.standardizedFileURL.path else { return }
        switch activation {
        case .currentPane: navigate?(url)
        case .newTab: openInNewTab(url)
        }
    }
    @objc func edit(_ sender: Any?) {
        if editor.isHidden {
            let focused = window?.firstResponder as? NSView
            previousResponder = (focused as? NSTextView).flatMap { $0.isFieldEditor ? $0.delegate as? NSView : $0 } ?? focused
        }
        editor.stringValue = current?.path ?? NSHomeDirectory() + "/"
        scroll.isHidden = true
        locations.isHidden = true
        editor.isHidden = false
        editButton.isHidden = false
        editButton.image = NSImage(systemSymbolName: "arrow.right", accessibilityDescription: "Go to folder")
        editButton.action = #selector(submit(_:))
        editButton.toolTip = "Go to folder — Return"
        editButton.setAccessibilityLabel("Go to folder")
        window?.makeFirstResponder(editor)
        editor.selectText(nil)
        requestCompletions()
    }
    func finish() {
        let focused = window?.firstResponder
        let restoreFocus = !editor.isHidden && (focused === editor || focused === editor.currentEditor() || focused === editButton)
        completionTask?.cancel()
        submissionTask?.cancel()
        editor.isHidden = true
        scroll.isHidden = false
        locations.isHidden = false
        editButton.isHidden = true
        editButton.image = NSImage(systemSymbolName: "pencil", accessibilityDescription: "Edit folder path")
        editButton.action = #selector(edit(_:))
        editButton.toolTip = "Edit path — Command-L"
        editButton.setAccessibilityLabel("Edit folder path")
        editor.stringValue = current?.path ?? ""
        if restoreFocus, let window {
            let target = previousResponder.flatMap { $0.window === window && !$0.isHiddenOrHasHiddenAncestor ? $0 : nil }
            window.makeFirstResponder(target)
        }
        previousResponder = nil
    }
    private var shortcuts: [(String, URL)] {
        [("Home", FileManager.default.homeDirectoryForCurrentUser),
         ("Desktop", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop")),
         ("Documents", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents")),
         ("Downloads", FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads"))]
        + application.volumes.map { ($0.title, $0.url) }
    }

    @objc private func submit(_ sender: Any?) {
        submissionTask?.cancel()
        completionTask?.cancel()
        let text = editor.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("?") {
            guard scopedTag == nil else { invalid?(OmnibarInputError.searchUnavailable); return }
            let query = String(text.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { invalid?(OmnibarInputError.emptyQuery); return }
            guard let search else { invalid?(OmnibarInputError.searchUnavailable); return }
            finish()
            search(query)
            return
        }
        let address: String
        do { address = try OmnibarSuggestions.path(text, current: current, shortcuts: shortcuts) }
        catch { invalid?(error); return }
        submissionTask = Task { [weak self, reader] in
            do {
                let url = try await reader.resolveFolderAddress(address)
                guard !Task.isCancelled, let self, !self.editor.isHidden,
                      self.editor.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) == text else { return }
                self.navigate?(url)
            } catch {
                guard !Task.isCancelled else { return }
                self?.invalid?(error)
            }
        }
    }
    func controlTextDidChange(_ notification: Notification) { submissionTask?.cancel(); requestCompletions() }
    func comboBoxSelectionDidChange(_ notification: Notification) {
        selectedSuggestion = editor.indexOfSelectedItem
    }
    private func requestCompletions() {
        completionTask?.cancel()
        selectedSuggestion = -1
        editor.removeAllItems()
        let text = editor.stringValue
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("?") else { return }
        let local = OmnibarSuggestions.locations(text, recent: application.recentFolders, shortcuts: shortcuts)
        editor.addItems(withObjectValues: local)
        guard let address = try? OmnibarSuggestions.path(text, current: current, shortcuts: shortcuts) else { return }
        completionTask = Task { [weak self, reader] in
            do {
                try await Task.sleep(for: .milliseconds(120))
                let suggestions = try await reader.completions(for: address)
                guard !Task.isCancelled, let self, !self.editor.isHidden, self.editor.stringValue == text else { return }
                var seen = Set<String>()
                let values = (suggestions.map { $0.path == "/" ? "/" : $0.path + "/" } + local)
                    .filter { seen.insert($0).inserted }.prefix(20)
                self.editor.removeAllItems()
                self.editor.addItems(withObjectValues: Array(values))
                self.selectedSuggestion = -1
            } catch {
                guard !Task.isCancelled, let self, !self.editor.isHidden, self.editor.stringValue == text else { return }
                self.editor.removeAllItems()
                self.editor.addItems(withObjectValues: local)
            }
        }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        if selector == #selector(NSResponder.cancelOperation(_:)) { finish(); return true }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            if selectedSuggestion >= 0, let value = editor.itemObjectValue(at: selectedSuggestion) as? String {
                editor.stringValue = value
                textView.string = value
            }
            submit(nil)
            return true
        }
        if selector == #selector(NSResponder.moveDown(_:)) || selector == #selector(NSResponder.moveUp(_:)) {
            guard editor.numberOfItems > 0 else { return true }
            completionTask?.cancel()
            let delta = selector == #selector(NSResponder.moveDown(_:)) ? 1 : -1
            selectedSuggestion = min(editor.numberOfItems - 1, max(0, selectedSuggestion + delta))
            editor.selectItem(at: selectedSuggestion)
            return true
        }
        if selector == #selector(NSResponder.insertTab(_:)), editor.numberOfItems > 0,
           let suggestion = editor.itemObjectValue(at: max(0, selectedSuggestion)) as? String {
            submissionTask?.cancel()
            editor.stringValue = suggestion
            textView.string = suggestion
            textView.setSelectedRange(NSRange(location: (suggestion as NSString).length, length: 0))
            requestCompletions()
            return true
        }
        return false
    }
}
