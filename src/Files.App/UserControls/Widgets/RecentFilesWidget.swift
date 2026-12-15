// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
final class RecentFilesWidget: NSView, NSTableViewDataSource, NSTableViewDelegate {
    private let viewModel: RecentFilesWidgetViewModel
    private let table = Table()
    private let empty = NSTextField(wrappingLabelWithString: "RecentItemDescription.Text".getLocalizedResource())
    private var height: NSLayoutConstraint!
    private var tableBottom: NSLayoutConstraint!
    private var emptyBottom: NSLayoutConstraint!
    private var subscription: AnyCancellable?

    init(_ viewModel: RecentFilesWidgetViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)

        // macOS: WinUI recent item ListView -> a headerless NSTableView within the Home scroll view.
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("RecentFiles")))
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.headerView = nil
        table.style = .plain
        table.backgroundColor = .clear
        table.usesAlternatingRowBackgroundColors = false
        table.selectionHighlightStyle = .none
        table.intercellSpacing = .zero
        // macOS: 24 pt rows, AppKit's list density, instead of WinUI's 32.
        table.rowHeight = 24
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(openClickedItem)
        table.setAccessibilityLabel("RecentFiles".getLocalizedResource())
        table.openRow = { [weak self] row in self?.openItem(at: row) }
        table.itemMenu = { [weak viewModel] row in
            guard let viewModel, viewModel.items.indices.contains(row) else { return nil }
            return viewModel.itemMenu(viewModel.items[row])
        }
        table.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: false)
        table.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: true)

        empty.alignment = .center
        empty.font = .systemFont(ofSize: NSFont.systemFontSize)
        empty.textColor = .secondaryLabelColor
        for view in [table, empty] as [NSView] {
            addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: topAnchor),
                view.leadingAnchor.constraint(equalTo: leadingAnchor),
                view.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
        }
        height = table.heightAnchor.constraint(equalToConstant: 0)
        height.isActive = true
        tableBottom = table.bottomAnchor.constraint(equalTo: bottomAnchor)
        emptyBottom = empty.bottomAnchor.constraint(equalTo: bottomAnchor)
        subscription = viewModel.changed.sink { [weak self] in self?.reload() }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func reload() {
        table.reloadData()
        let count = viewModel.items.count
        height.constant = table.rowHeight * CGFloat(count)
        table.isHidden = count == 0
        empty.isHidden = count != 0
        if count == 0 {
            tableBottom.isActive = false
            emptyBottom.isActive = true
        } else {
            emptyBottom.isActive = false
            tableBottom.isActive = true
        }
    }

    @objc private func openClickedItem() { openItem(at: table.clickedRow) }

    private func openItem(at row: Int) {
        guard viewModel.items.indices.contains(row) else { return }
        viewModel.navigateToPath(viewModel.items[row].url.path, isFolder: false)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { viewModel.items.count }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let identifier = NSUserInterfaceItemIdentifier("RecentRow")
        if let existing = tableView.makeView(withIdentifier: identifier, owner: self) as? Row { return existing }
        let view = Row()
        view.identifier = identifier
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("RecentCell")
        let cell = tableView.makeView(withIdentifier: identifier, owner: self) as? Cell ?? Cell()
        cell.identifier = identifier
        let item = viewModel.items[row]
        let name = viewModel.displayName(item)
        cell.name.stringValue = name
        cell.path.stringValue = item.url.path
        // macOS: the Shell thumbnail provider -> NSWorkspace file icons without reading file contents.
        cell.icon.image = NSWorkspace.shared.icon(forFile: item.url.path)
        cell.toolTip = item.url.path
        cell.setAccessibilityLabel(name)
        return cell
    }

    // macOS: WinUI StorageItems drag data -> an NSURL pasteboard writer for the file.
    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        viewModel.items[row].url as NSURL
    }

    private final class Table: NSTableView {
        var openRow: ((Int) -> Void)?
        var itemMenu: ((Int) -> NSMenu?)?

        override func menu(for event: NSEvent) -> NSMenu? {
            itemMenu?(row(at: convert(event.locationInWindow, from: nil))) ?? super.menu(for: event)
        }

        override func mouseDown(with event: NSEvent) {
            let index = row(at: convert(event.locationInWindow, from: nil))
            let row = index >= 0 ? rowView(atRow: index, makeIfNecessary: false) as? Row : nil
            row?.isPressed = true
            defer { row?.isPressed = false }
            super.mouseDown(with: event)
        }

        override func keyDown(with event: NSEvent) {
            if selectedRow >= 0, ["\r", "\u{3}", " "].contains(event.charactersIgnoringModifiers ?? "") {
                openRow?(selectedRow)
            } else {
                super.keyDown(with: event)
            }
        }
    }

    private final class Row: NSTableRowView {
        private var isHovered = false
        private var tracking: NSTrackingArea?
        var isPressed = false { didSet { needsDisplay = true } }

        override func updateTrackingAreas() {
            if let tracking { removeTrackingArea(tracking) }
            let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                      owner: self, userInfo: nil)
            addTrackingArea(area)
            tracking = area
            super.updateTrackingAreas()
        }

        override func mouseEntered(with event: NSEvent) { isHovered = true; needsDisplay = true }
        override func mouseExited(with event: NSEvent) { isHovered = false; needsDisplay = true }

        override func drawBackground(in dirtyRect: NSRect) {
            guard isPressed || isHovered || isSelected else { return }
            // macOS: WinUI list pointer brushes -> the system fills Home's other items use.
            (isPressed ? NSColor.tertiarySystemFill : NSColor.quaternarySystemFill).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
        }
    }

    private final class Cell: NSTableCellView {
        let name = NSTextField(labelWithString: "")
        let path = NSTextField(labelWithString: "")
        let icon = WidgetContainerItem.imageView(nil, size: 16)

        init() {
            super.init(frame: .zero)
            path.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            path.textColor = .secondaryLabelColor
            for label in [name, path] {
                label.lineBreakMode = .byTruncatingTail
                label.translatesAutoresizingMaskIntoConstraints = false
            }
            // macOS: 6 pt insets and icon gap, AppKit's list spacing, instead of WinUI's 12 and 14.
            addSubview(icon)
            addSubview(name)
            addSubview(path)
            NSLayoutConstraint.activate([
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                name.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
                name.centerYAnchor.constraint(equalTo: centerYAnchor),
                path.leadingAnchor.constraint(equalTo: name.trailingAnchor, constant: 14),
                path.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
                path.centerYAnchor.constraint(equalTo: centerYAnchor),
                path.widthAnchor.constraint(equalTo: name.widthAnchor)
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
    }
}
