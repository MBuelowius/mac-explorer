import AppKit
import ExplorerCore

@MainActor
private final class HomeDocument: NSView {
    var didLayout: (() -> Void)?
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); didLayout?() }
}

@MainActor
private final class RecentFilesScroll: NSScrollView {
    override func layout() {
        super.layout()
        guard let table = documentView as? NSTableView, contentSize.width > 0 else { return }
        table.setFrameSize(NSSize(width: contentSize.width, height: table.frame.height))
        table.sizeLastColumnToFit()
    }
}

@MainActor
final class LocationButton: NSButton {
    var url: URL!
    var openInNewTab: ((URL) -> Void)?
    private var tabPress: LocationTabPress?

    override func mouseDown(with event: NSEvent) {
        if !beginTabPress(event) { super.mouseDown(with: event) }
    }

    override func mouseDragged(with event: NSEvent) {
        guard tabPress?.buttonNumber == 0 else { super.mouseDragged(with: event); return }
        highlight(isEnabled && bounds.contains(convert(event.locationInWindow, from: nil)))
    }

    override func mouseUp(with event: NSEvent) {
        guard tabPress?.buttonNumber == 0 else { super.mouseUp(with: event); return }
        finishTabPress(event)
    }

    override func otherMouseDown(with event: NSEvent) {
        if !beginTabPress(event) { super.otherMouseDown(with: event) }
    }

    override func otherMouseDragged(with event: NSEvent) {
        guard event.buttonNumber == 2, tabPress?.buttonNumber == 2 else { super.otherMouseDragged(with: event); return }
        highlight(isEnabled && bounds.contains(convert(event.locationInWindow, from: nil)))
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2, tabPress?.buttonNumber == 2 else { super.otherMouseUp(with: event); return }
        finishTabPress(event)
    }

    private func beginTabPress(_ event: NSEvent) -> Bool {
        tabPress = nil
        guard isEnabled, openInNewTab != nil, bounds.contains(convert(event.locationInWindow, from: nil)),
              let press = LocationTabPress(event: event, url: url) else { return false }
        tabPress = press
        highlight(true)
        return true
    }

    private func finishTabPress(_ event: NSEvent) {
        let press = tabPress
        tabPress = nil
        highlight(false)
        guard let press, press.matchesRelease(event), isEnabled,
              bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        openInNewTab?(press.url)
    }
}

struct LocationTabPress {
    let url: URL
    let buttonNumber: Int

    init?(event: NSEvent, url: URL?) {
        guard !event.modifierFlags.contains(.control), let url, url.isFileURL else { return nil }
        switch event.type {
        case .leftMouseDown where event.modifierFlags.contains(.command): buttonNumber = 0
        case .otherMouseDown where event.buttonNumber == 2: buttonNumber = 2
        default: return nil
        }
        self.url = url
    }

    func matchesRelease(_ event: NSEvent) -> Bool {
        buttonNumber == 0 ? event.type == .leftMouseUp : event.type == .otherMouseUp && event.buttonNumber == 2
    }
}

enum HomeLocationDestination: CaseIterable, Equatable {
    case newTab, newWindow, otherPane

    var title: String {
        switch self {
        case .newTab: "Open in New Tab"
        case .newWindow: "Open in New Window"
        case .otherPane: "Open in Other Pane"
        }
    }
}

@MainActor
final class HomeView: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    var standardLocations: @MainActor () -> [(String, URL)] = { HomeLocations.standard }
    private let stack = NSStackView()
    private let recentTable = RecentFilesTable()
    private var recent: [FileEntry] = []
    private weak var application: ExplorerApp?
    private let widgets = LocationSections(key: "home.widgets", titles: ["Quick Access", "Cloud Drives", "Locations", "Recent Folders", "Devices and Drives", "Recent Files"])
    private var widgetStarts: [(String, Int)] = []
    private var locationRows: [(row: NSStackView, spacer: NSView?, widths: [NSLayoutConstraint])] = []
    private var headingRows: [NSStackView] = []
    private var updatingRecent = false
    private weak var firstControl: NSView?
    var navigate: ((URL) -> Void)?
    var openDestination: ((URL, HomeLocationDestination) -> Void)?
    var open: ((FileEntry) -> Void)?
    var selectionChanged: (([FileEntry]) -> Void)?
    var selected: [FileEntry] { recentTable.selectedRowIndexes.compactMap { recent.indices.contains($0) ? recent[$0] : nil } }
    var preferredFirstResponder: NSView {
        _ = view
        return recentTable.isDescendant(of: stack) ? recentTable : (firstControl ?? view)
    }
    func refreshLabels() { if isViewLoaded { recentTable.reloadData() } }

    override func loadView() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.backgroundColor = .textBackgroundColor
        let document = HomeDocument()
        document.didLayout = { [weak self] in self?.updateRows() }
        scroll.documentView = document
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(stack)
        document.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -24),
            stack.topAnchor.constraint(equalTo: document.topAnchor, constant: 22),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24)
        ])
        view = scroll
        recentTable.style = .fullWidth
        recentTable.rowHeight = 34
        recentTable.allowsMultipleSelection = true
        recentTable.autoresizingMask = [.width]
        recentTable.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        for (title, id, width) in [("Name", "name", 240.0), ("Location", "location", 220.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = width
            column.minWidth = id == "name" ? 100 : 80
            recentTable.addTableColumn(column)
        }
        recentTable.dataSource = self
        recentTable.delegate = self
        recentTable.openSelection = { [weak self] in self?.openRecent(nil) }
        recentTable.target = self
        recentTable.doubleAction = #selector(openRecent(_:))
        recentTable.setAccessibilityLabel("Recently opened files")
        let menu = NSMenu()
        menu.delegate = self
        recentTable.menu = menu
    }

    func update(application: ExplorerApp) {
        _ = view
        self.application = application
        widgetStarts = []
        let selectedURLs = selected.map(\.url)
        let restoreRecentFocus = view.window?.firstResponder === recentTable
        updatingRecent = true
        defer {
            updatingRecent = false
            if restoreRecentFocus { view.window?.makeFirstResponder(preferredFirstResponder) }
            selectionChanged?(selected)
        }
        locationRows = []
        headingRows = []
        recentTable.removeFromSuperview()
        for child in stack.arrangedSubviews { stack.removeArrangedSubview(child); child.removeFromSuperview() }
        let heading = NSTextField(labelWithString: "Home")
        heading.font = .systemFont(ofSize: 26, weight: .bold)
        let customize = NSButton(title: "Customize Home…", target: self, action: #selector(customizeHome(_:)))
        customize.bezelStyle = .push
        firstControl = customize
        let headingRow = NSStackView(views: [heading, NSView(), customize])
        headingRows.append(headingRow)
        fullWidth(headingRow)
        section("Quick Access")
        locations(application.favorites.map { ($0 == FileManager.default.homeDirectoryForCurrentUser ? "Home Folder" : $0.lastPathComponent, $0) })
        if application.favorites.isEmpty { emptyMessage("Pin folders to Quick Access to find them here.") }
        section("Cloud Drives")
        locations(application.cloudDrives.map { ($0.title, $0.url) })
        if let error = application.cloudDiscoveryError {
            let label = NSTextField(wrappingLabelWithString: "Cloud locations could not be read: \(error)")
            label.textColor = .secondaryLabelColor
            fullWidth(label)
        } else if application.cloudDrives.isEmpty { emptyMessage("No cloud drives detected.") }
        let useful = standardLocations().filter { !application.favorites.contains($0.1) }
        section("Locations")
        locations(useful)
        if useful.isEmpty { emptyMessage("Your useful locations are already in Quick Access.") }
        section("Recent Folders")
        locations(Array(application.recentFolders.prefix(6)).map { ($0.lastPathComponent, $0) })
        if application.recentFolders.isEmpty { emptyMessage("Folders you visit appear here.") }
        let connect = NSButton(title: "Connect to Server…", target: self, action: #selector(connectServer(_:)))
        connect.bezelStyle = .push
        section("Devices and Drives", action: connect)

        for volume in application.volumes {
            let button = locationButton(volume.title, url: volume.url)
            let label = NSTextField(labelWithString: volume.availableCapacity.map { available in
                let free = ByteCountFormatter.string(fromByteCount: available, countStyle: .file)
                return volume.totalCapacity.map { "\(free) available of \(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file))" } ?? "\(free) available"
            } ?? (volume.isLocal ? "Local volume" : "Network volume"))
            label.textColor = .secondaryLabelColor
            label.font = .systemFont(ofSize: 11)
            label.lineBreakMode = .byTruncatingMiddle
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.toolTip = label.stringValue
            let details = NSStackView(views: [button, label])
            details.orientation = .vertical
            details.alignment = .leading
            details.spacing = 3
            button.widthAnchor.constraint(lessThanOrEqualTo: details.widthAnchor).isActive = true
            label.widthAnchor.constraint(lessThanOrEqualTo: details.widthAnchor).isActive = true
            if let total = volume.totalCapacity, total > 0, let available = volume.availableCapacity {
                let meter = NSProgressIndicator()
                meter.style = .bar
                meter.isIndeterminate = false
                meter.minValue = 0
                meter.maxValue = Double(total)
                meter.doubleValue = Double(max(0, total - max(0, available)))
                meter.setAccessibilityLabel("Storage used on \(volume.title)")
                meter.setAccessibilityValue(label.stringValue)
                details.addArrangedSubview(meter)
                meter.widthAnchor.constraint(equalTo: details.widthAnchor).isActive = true
            }

            let row = NSStackView(views: [details, NSView()])
            row.alignment = .centerY
            if volume.canEject {
                let eject = LocationButton(image: NSImage(systemSymbolName: "eject", accessibilityDescription: "Eject \(volume.title)")!, target: self, action: #selector(ejectVolume(_:)))
                eject.url = volume.url
                eject.bezelStyle = .accessoryBarAction
                eject.toolTip = "Eject \(volume.title)"
                eject.setAccessibilityLabel("Eject \(volume.title)")
                eject.isEnabled = !application.isOperating && !application.ejecting.contains(volume.url)
                row.addArrangedSubview(eject)
            }
            fullWidth(row)
        }
        let clear = NSButton(title: "Clear", target: self, action: #selector(clearRecent(_:)))
        clear.bezelStyle = .accessoryBarAction
        clear.setAccessibilityLabel("Clear recently opened files")
        recent = application.recent.compactMap { try? FileEntry(url: $0) }
        let unavailableCount = application.recent.count - recent.count
        clear.isEnabled = !application.recent.isEmpty

        recentTable.setAccessibilityHelp("Use the arrow keys to select files, Return to open, and Space for Quick Look.")

        section("Recent Files", action: clear)
        if unavailableCount > 0 {
            let notice = NSTextField(wrappingLabelWithString: "\(unavailableCount) recent item\(unavailableCount == 1 ? " is" : "s are") unavailable. Reconnect the drive or check access permissions to show them.")
            notice.textColor = .secondaryLabelColor
            fullWidth(notice)
        }

        if recent.isEmpty {
            recentTable.deselectAll(nil)
            emptyMessage(application.recent.isEmpty ? "Files you open in Mac Explorer appear here." : "No recent files are currently accessible.")
        } else {
            let scroll = RecentFilesScroll()
            scroll.documentView = recentTable
            scroll.hasVerticalScroller = true
            scroll.hasHorizontalScroller = true
            scroll.autohidesScrollers = true
            fullWidth(scroll)
            scroll.heightAnchor.constraint(equalToConstant: min(340, CGFloat(recent.count) * 34 + 28)).isActive = true
            recentTable.reloadData()
            recentTable.selectRowIndexes(IndexSet(recent.indices.filter { selectedURLs.contains(recent[$0].url) }), byExtendingSelection: false)
        }
        let views = stack.arrangedSubviews
        let groups = widgetStarts.enumerated().map { index, widget in
            (widget.0, Array(views[widget.1..<(index + 1 < widgetStarts.count ? widgetStarts[index + 1].1 : views.count)]))
        }
        for (_, children) in groups { for child in children { stack.removeArrangedSubview(child); child.removeFromSuperview() } }
        for title in widgets.order where widgets.visible(title) {
            for child in groups.first(where: { $0.0 == title })?.1 ?? [] { fullWidth(child) }
        }
        if !widgets.visible("Recent Files") { recentTable.deselectAll(nil) }
        let picker = NSButton(title: "Open Folder…", target: nil, action: #selector(ExplorerWindow.openFolder(_:)))
        picker.bezelStyle = .push
        stack.addArrangedSubview(picker)
        updateRows()
    }

    private func updateRows() {
        guard stack.bounds.width > 0 else { return }
        let compact = stack.bounds.width < 360
        for item in locationRows {
            let orientation: NSUserInterfaceLayoutOrientation = compact ? .vertical : .horizontal
            guard item.row.orientation != orientation else { continue }
            item.row.orientation = orientation
            item.row.alignment = compact ? .leading : .centerY
            item.row.spacing = compact ? 8 : 16
            item.spacer?.isHidden = compact
            if compact { NSLayoutConstraint.activate(item.widths) }
            else { NSLayoutConstraint.deactivate(item.widths) }
        }
        for row in headingRows {
            let orientation: NSUserInterfaceLayoutOrientation = stack.bounds.width < 320 ? .vertical : .horizontal
            guard row.orientation != orientation else { continue }
            row.orientation = orientation
            row.alignment = orientation == .vertical ? .leading : .centerY
            row.views[1].isHidden = orientation == .vertical
        }
    }

    private func emptyMessage(_ text: String) {
        let label = NSTextField(wrappingLabelWithString: text)
        label.textColor = .secondaryLabelColor
        fullWidth(label)
    }

    private func fullWidth(_ view: NSView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func section(_ title: String, action: NSView? = nil) {
        widgetStarts.append((title, stack.arrangedSubviews.count))
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        let row = NSStackView(views: [label, NSView()])
        row.alignment = .centerY
        if let action {
            row.addArrangedSubview(action)
            headingRows.append(row)
        }
        fullWidth(row)
        stack.setCustomSpacing(10, after: row)
    }

    private func locations(_ locations: [(String, URL)]) {
        for index in stride(from: 0, to: locations.count, by: 2) {
            let row = NSStackView()
            row.distribution = .fillEqually
            row.spacing = 16
            var widths: [NSLayoutConstraint] = []
            for item in locations[index..<min(index + 2, locations.count)] {
                let button = locationButton(item.0, url: item.1)
                row.addArrangedSubview(button)
                button.heightAnchor.constraint(equalToConstant: 32).isActive = true
                widths.append(button.widthAnchor.constraint(equalTo: row.widthAnchor))
            }
            let spacer = row.arrangedSubviews.count == 1 ? NSView() : nil
            if let spacer { row.addArrangedSubview(spacer) }
            locationRows.append((row, spacer, widths))
            fullWidth(row)
        }
    }

    func locationButton(_ title: String, url: URL) -> LocationButton {
        let button = LocationButton(title: title, target: self, action: #selector(openLocation(_:)))
        button.url = url
        if openDestination != nil {
            button.openInNewTab = { [weak self] url in self?.openDestination?(url, .newTab) }
        }
        button.isBordered = false
        button.alignment = .left
        button.image = NSWorkspace.shared.icon(forFile: url.path)
        button.image?.size = NSSize(width: 24, height: 24)
        button.imagePosition = .imageLeading
        button.imageScaling = .scaleProportionallyDown
        button.lineBreakMode = .byTruncatingMiddle
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.toolTip = url.path
        button.setAccessibilityLabel("Open \(title)")
        let menu = NSMenu()
        if openDestination != nil {
            for destination in HomeLocationDestination.allCases {
                menu.addItem(LocationMenuItem(destination.title) { [weak self] in
                    self?.openDestination?(url, destination)
                })
            }
            menu.addItem(.separator())
        }
        menu.addItem(LocationMenuItem(application?.favorites.contains(url) == true ? "Unpin from Quick Access" : "Pin to Quick Access") { [weak self] in
            guard let self, let app = self.application else { return }
            if app.favorites.contains(url) { app.unpin(url) } else { app.pin(url) }
            self.update(application: app)
        })
        if application?.recentFolders.contains(url) == true {
            menu.addItem(LocationMenuItem("Remove from Recent Folders") { [weak self] in
                guard let self, let app = self.application else { return }
                UserDefaults.standard.set(app.recentFolders.filter { $0 != url }.map(\.path), forKey: "recentFolders")
                self.update(application: app)
            })
        }
        button.menu = menu
        return button
    }

    @objc private func customizeHome(_ sender: NSButton) {
        widgets.menu { [weak self] in
            guard let self, let app = self.application else { return }
            self.update(application: app)
        }.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    @objc private func connectServer(_ sender: Any?) { HomeLocations.connect(from: view.window) }
    @objc private func openLocation(_ sender: LocationButton) { navigate?(sender.url) }
    @objc private func ejectVolume(_ sender: LocationButton) { (NSApp.delegate as! ExplorerApp).eject(sender.url) }
    @objc private func clearRecent(_ sender: Any?) { (NSApp.delegate as! ExplorerApp).clearRecent() }
    @objc private func openRecent(_ sender: Any?) { for entry in selected { open?(entry) } }
    func numberOfRows(in tableView: NSTableView) -> Int { recent.count }
    func tableViewSelectionDidChange(_ notification: Notification) { if !updatingRecent { selectionChanged?(selected) } }
    func menuNeedsUpdate(_ menu: NSMenu) {
        if recentTable.clickedRow >= 0, !recentTable.selectedRowIndexes.contains(recentTable.clickedRow) {
            recentTable.selectRowIndexes(IndexSet(integer: recentTable.clickedRow), byExtendingSelection: false)
        }
        guard let controller = view.window?.windowController as? ExplorerWindow else { return }
        let contents = controller.fileContextMenu()
        menu.removeAllItems()
        for item in contents.items { contents.removeItem(item); menu.addItem(item) }
        menu.addItem(.separator())
        let urls = selected.map(\.url)
        let remove = LocationMenuItem("Remove from Recent Files") { [weak self] in
            guard let self, let app = self.application else { return }
            UserDefaults.standard.set(app.recent.filter { !urls.contains($0) }.map(\.path), forKey: "recent")
            self.update(application: app)
        }
        remove.isEnabled = !urls.isEmpty
        menu.addItem(remove)
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = recent[row]
        let label = NSTextField(labelWithString: tableColumn?.identifier.rawValue == "name" ? entry.displayName(hidingExtension: UserDefaults.standard.bool(forKey: "hideExtensions")) : entry.url.deletingLastPathComponent().path)
        label.lineBreakMode = .byTruncatingMiddle
        let cell = FileCell()
        cell.metadata = tableColumn?.identifier.rawValue != "name"
        if cell.metadata { label.textColor = .secondaryLabelColor }
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        cell.toolTip = entry.url.path
        cell.textField = label
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8), label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        return cell
    }
}
