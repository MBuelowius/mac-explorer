// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
public final class SidebarView: NSView, NSTableViewDataSource, NSTableViewDelegate {
    public struct Item {
        public let title: String
        public let symbolName: String
        public let url: URL

        public init(title: String, symbolName: String, url: URL) {
            self.title = title
            self.symbolName = symbolName
            self.url = url
        }
    }

    private enum Row {
        case home(Item)
        case heading(String)
        case item(Item)
    }

    private let paneColumnGrid = NSGlassEffectView()
    private let menuItemHostScrollViewer = NSScrollView()
    private let menuItemsHost = NSTableView()
    private let innerContent: NSView
    private var rows: [Row] = []

    private let paneWidth: CGFloat
    private var contentLeading: NSLayoutConstraint!
    private var isMinimal = false

    public init(
        innerContent: NSView,
        openPaneLength: CGFloat = 240,
        paneBackgroundBrush: NSColor,
        accessibilityLabel: String
    ) {
        self.innerContent = innerContent
        paneWidth = min(openPaneLength, 480)
        super.init(frame: .zero)

        configureMenuItemsHost(accessibilityLabel: accessibilityLabel)

        // macOS: SidebarView's floating WinUI card background -> a native Liquid Glass pane.
        paneColumnGrid.cornerRadius = 8
        paneColumnGrid.tintColor = paneBackgroundBrush
        let paneContent = NSView()
        paneColumnGrid.contentView = paneContent
        paneContent.addSubview(menuItemHostScrollViewer)
        menuItemHostScrollViewer.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            menuItemHostScrollViewer.topAnchor.constraint(equalTo: paneContent.topAnchor, constant: 2),
            menuItemHostScrollViewer.leadingAnchor.constraint(equalTo: paneContent.leadingAnchor, constant: 4),
            menuItemHostScrollViewer.trailingAnchor.constraint(equalTo: paneContent.trailingAnchor, constant: -4),
            menuItemHostScrollViewer.bottomAnchor.constraint(equalTo: paneContent.bottomAnchor)
        ])

        addSubview(innerContent)
        addSubview(paneColumnGrid)
        innerContent.translatesAutoresizingMaskIntoConstraints = false
        paneColumnGrid.translatesAutoresizingMaskIntoConstraints = false

        contentLeading = innerContent.leadingAnchor.constraint(equalTo: leadingAnchor, constant: paneWidth + 2)
        NSLayoutConstraint.activate([
            contentLeading,
            innerContent.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            innerContent.topAnchor.constraint(equalTo: topAnchor),
            innerContent.bottomAnchor.constraint(equalTo: bottomAnchor),
            paneColumnGrid.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            paneColumnGrid.topAnchor.constraint(equalTo: topAnchor),
            paneColumnGrid.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            paneColumnGrid.widthAnchor.constraint(equalToConstant: paneWidth - 10)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    private func configureMenuItemsHost(accessibilityLabel: String) {
        menuItemsHost.headerView = nil
        menuItemsHost.style = .sourceList
        menuItemsHost.backgroundColor = .clear
        menuItemsHost.intercellSpacing = .zero
        menuItemsHost.rowHeight = 32
        menuItemsHost.allowsEmptySelection = false
        menuItemsHost.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        menuItemsHost.dataSource = self
        menuItemsHost.delegate = self
        menuItemsHost.setAccessibilityLabel(accessibilityLabel)
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("MenuItemsHost"))
        column.resizingMask = .autoresizingMask
        menuItemsHost.addTableColumn(column)

        menuItemHostScrollViewer.drawsBackground = false
        menuItemHostScrollViewer.hasVerticalScroller = true
        menuItemHostScrollViewer.autohidesScrollers = true
        menuItemHostScrollViewer.documentView = menuItemsHost
        menuItemHostScrollViewer.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 16, right: 0)
    }

    public func setMenuItems(
        home: Item,
        pinnedTitle: String,
        pinned: [Item],
        drivesTitle: String,
        drives: [Item]
    ) {
        rows = [.home(home), .heading(pinnedTitle)] + pinned.map(Row.item)
        rows += [.heading(drivesTitle)] + drives.map(Row.item)
        menuItemsHost.reloadData()
        menuItemsHost.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
    }

    public func setDisplayMode(isMinimal: Bool, isPaneOpen: Bool) {
        self.isMinimal = isMinimal
        paneColumnGrid.isHidden = !isPaneOpen
        contentLeading.constant = isMinimal || !isPaneOpen ? 8 : paneWidth + 2
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let hitView = super.hitTest(point)
        if isMinimal, !paneColumnGrid.isHidden,
           let hitView, hitView.isDescendant(of: innerContent) {
            return self
        }
        return hitView
    }

    public var onLightDismiss: (() -> Void)?

    public override func mouseDown(with event: NSEvent) {
        if isMinimal, !paneColumnGrid.isHidden {
            onLightDismiss?()
        } else {
            super.mouseDown(with: event)
        }
    }

    public func numberOfRows(in tableView: NSTableView) -> Int {
        rows.count
    }

    public func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool {
        if case .heading = rows[row] { return true }
        return false
    }

    public func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        if case .home = rows[row] { return true }
        return false
    }

    public func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        self.tableView(tableView, isGroupRow: row) ? 28 : 32
    }

    public func tableView(
        _ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int
    ) -> NSView? {
        switch rows[row] {
        case let .heading(title):
            return headingCell(title)
        case let .home(item), let .item(item):
            return itemCell(item)
        }
    }

    private func headingCell(_ title: String) -> NSTableCellView {
        let cell = NSTableCellView()
        let label = NSTextField(labelWithString: title)
        label.font = .systemFont(ofSize: 11, weight: .semibold)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        label.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(label)
        cell.textField = label
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            label.trailingAnchor.constraint(lessThanOrEqualTo: cell.trailingAnchor, constant: -8),
            label.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    private func itemCell(_ item: Item) -> NSTableCellView {
        let cell = NSTableCellView()
        let imageView = NSImageView()
        imageView.image = NSImage(systemSymbolName: item.symbolName, accessibilityDescription: nil)
        imageView.symbolConfiguration = .init(pointSize: 14, weight: .regular)
        imageView.contentTintColor = .secondaryLabelColor
        imageView.setAccessibilityElement(false)

        let label = NSTextField(labelWithString: item.title)
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        let itemContent = NSStackView(views: [imageView, label])
        itemContent.alignment = .centerY
        itemContent.spacing = 8
        itemContent.translatesAutoresizingMaskIntoConstraints = false
        cell.addSubview(itemContent)
        cell.textField = label
        cell.imageView = imageView
        cell.toolTip = item.url.path

        NSLayoutConstraint.activate([
            imageView.widthAnchor.constraint(equalToConstant: 16),
            itemContent.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 8),
            itemContent.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -8),
            itemContent.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }
}
