import AppKit
import ExplorerCore

@MainActor
private final class HomeDocument: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class LocationButton: NSButton {
    var url: URL!
}

@MainActor
final class HomeView: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    private let stack = NSStackView()
    private let recentTable = NSTableView()
    private var recent: [FileEntry] = []
    var navigate: ((URL) -> Void)?
    var open: ((FileEntry) -> Void)?
    var selectionChanged: (([FileEntry]) -> Void)?
    var selected: [FileEntry] { recentTable.selectedRowIndexes.compactMap { recent.indices.contains($0) ? recent[$0] : nil } }
    func refreshLabels() { if isViewLoaded { recentTable.reloadData() } }

    override func loadView() {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let document = HomeDocument()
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
        recentTable.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        for (title, id, width) in [("Name", "name", 240.0), ("Location", "location", 220.0)] {
            let column = NSTableColumn(identifier: .init(id))
            column.title = title
            column.width = width
            column.minWidth = 140
            recentTable.addTableColumn(column)
        }
        recentTable.dataSource = self
        recentTable.delegate = self
        recentTable.target = self
        recentTable.doubleAction = #selector(openRecent(_:))
        recentTable.setAccessibilityLabel("Recently opened files")
        let menu = NSMenu()
        menu.delegate = self
        recentTable.menu = menu
    }

    func update(application: ExplorerApp) {
        _ = view
        let selectedURLs = selected.map(\.url)
        recentTable.removeFromSuperview()
        for child in stack.arrangedSubviews { stack.removeArrangedSubview(child); child.removeFromSuperview() }
        let heading = NSTextField(labelWithString: "Home")
        heading.font = .systemFont(ofSize: 26, weight: .bold)
        stack.addArrangedSubview(heading)
        section("Quick Access")
        locations(application.favorites.map { ($0 == FileManager.default.homeDirectoryForCurrentUser ? "Home Folder" : $0.lastPathComponent, $0) })
        if !application.cloudDrives.isEmpty {
            section("Cloud Drives")
            locations(application.cloudDrives.map { ($0.title, $0.url) })
        }
        if let error = application.cloudDiscoveryError {
            let label = NSTextField(wrappingLabelWithString: "Cloud locations could not be read: \(error)")
            label.textColor = .secondaryLabelColor
            stack.addArrangedSubview(label)
        }
        section("Devices and Drives")
        for volume in application.volumes {
            let button = locationButton(volume.title, url: volume.url)
            let label = NSTextField(labelWithString: volume.availableCapacity.map { available in
                let free = ByteCountFormatter.string(fromByteCount: available, countStyle: .file)
                return volume.totalCapacity.map { "\(free) available of \(ByteCountFormatter.string(fromByteCount: $0, countStyle: .file))" } ?? "\(free) available"
            } ?? (volume.isLocal ? "Local volume" : "Network volume"))
            label.textColor = .secondaryLabelColor
            label.font = .systemFont(ofSize: 11)
            let details = NSStackView(views: [button, label])
            details.orientation = .vertical
            details.alignment = .leading
            details.spacing = 3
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
        clear.isEnabled = !application.recent.isEmpty
        section("Recent Files", action: clear)
        if recent.isEmpty {
            let label = NSTextField(wrappingLabelWithString: "Files you open in Mac Explorer appear here.")
            label.textColor = .secondaryLabelColor
            stack.addArrangedSubview(label)
        } else {
            let scroll = NSScrollView()
            scroll.documentView = recentTable
            scroll.hasVerticalScroller = true
            fullWidth(scroll)
            scroll.heightAnchor.constraint(equalToConstant: min(340, CGFloat(recent.count) * 34 + 28)).isActive = true
            recentTable.reloadData()
            recentTable.selectRowIndexes(IndexSet(recent.indices.filter { selectedURLs.contains(recent[$0].url) }), byExtendingSelection: false)
        }
        let picker = NSButton(title: "Open Folder…", target: nil, action: #selector(ExplorerWindow.openFolder(_:)))
        picker.bezelStyle = .push
        stack.addArrangedSubview(picker)
        selectionChanged?(selected)
    }

    private func fullWidth(_ view: NSView) {
        stack.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }

    private func section(_ title: String, action: NSView? = nil) {
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 15, weight: .semibold)
        let row = NSStackView(views: [label, NSView()])
        row.alignment = .centerY
        if let action { row.addArrangedSubview(action) }
        fullWidth(row)
        stack.setCustomSpacing(10, after: row)
    }

    private func locations(_ locations: [(String, URL)]) {
        for index in stride(from: 0, to: locations.count, by: 2) {
            let row = NSStackView()
            row.distribution = .fillEqually
            row.spacing = 16
            for item in locations[index..<min(index + 2, locations.count)] {
                row.addArrangedSubview(locationButton(item.0, url: item.1))
            }
            if row.arrangedSubviews.count == 1 { row.addArrangedSubview(NSView()) }
            fullWidth(row)
            row.heightAnchor.constraint(equalToConstant: 32).isActive = true
        }
    }

    private func locationButton(_ title: String, url: URL) -> LocationButton {
        let button = LocationButton(title: title, target: self, action: #selector(openLocation(_:)))
        button.url = url
        button.isBordered = false
        button.alignment = .left
        button.image = NSWorkspace.shared.icon(forFile: url.path)
        button.image?.size = NSSize(width: 24, height: 24)
        button.imagePosition = .imageLeading
        button.imageScaling = .scaleProportionallyDown
        button.lineBreakMode = .byTruncatingMiddle
        button.toolTip = url.path
        button.setAccessibilityLabel("Open \(title)")
        return button
    }

    @objc private func openLocation(_ sender: LocationButton) { navigate?(sender.url) }
    @objc private func ejectVolume(_ sender: LocationButton) { (NSApp.delegate as! ExplorerApp).eject(sender.url) }
    @objc private func clearRecent(_ sender: Any?) { (NSApp.delegate as! ExplorerApp).clearRecent() }
    @objc private func openRecent(_ sender: Any?) { if let entry = selected.first { open?(entry) } }
    func numberOfRows(in tableView: NSTableView) -> Int { recent.count }
    func tableViewSelectionDidChange(_ notification: Notification) { selectionChanged?(selected) }
    func menuNeedsUpdate(_ menu: NSMenu) {
        if recentTable.clickedRow >= 0, !recentTable.selectedRowIndexes.contains(recentTable.clickedRow) {
            recentTable.selectRowIndexes(IndexSet(integer: recentTable.clickedRow), byExtendingSelection: false)
        }
        guard let controller = view.window?.windowController as? ExplorerWindow else { return }
        let contents = controller.fileContextMenu()
        menu.removeAllItems()
        for item in contents.items { contents.removeItem(item); menu.addItem(item) }
    }
    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = recent[row]
        let label = NSTextField(labelWithString: tableColumn?.identifier.rawValue == "name" ? entry.displayName(hidingExtension: UserDefaults.standard.bool(forKey: "hideExtensions")) : entry.url.deletingLastPathComponent().path)
        label.lineBreakMode = .byTruncatingMiddle
        let cell = NSTableCellView()
        cell.textField = label
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        NSLayoutConstraint.activate([label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8), label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)])
        return cell
    }
}
