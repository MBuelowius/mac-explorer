// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: the WinUI ListViews of access control entries on the security pages -> one bordered NSTableView with a
// column per entry field. Both pages show it, so it lives here once.
@MainActor
final class AccessControlEntriesTable: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    struct Column {
        let title: String
        let width: CGFloat
        let value: (AccessControlEntry) -> (text: String, symbol: String?)
    }

    private let table = NSTableView()
    private let columns: [Column]
    private var entries: [AccessControlEntry] = []
    var selectionChanged: ((AccessControlEntry?) -> Void)?

    init(_ columns: [Column]) {
        self.columns = columns
        super.init(frame: .zero)
        for (index, column) in columns.enumerated() {
            let tableColumn = NSTableColumn(identifier: .init("\(index)"))
            tableColumn.title = column.title
            tableColumn.width = column.width
            table.addTableColumn(tableColumn)
        }
        if columns.count == 1 { table.headerView = nil }
        table.style = .inset
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        documentView = table
        hasVerticalScroller = true
        autohidesScrollers = true
        borderType = .bezelBorder
        heightAnchor.constraint(equalToConstant: 150).isActive = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func reload(_ entries: [AccessControlEntry], selected: AccessControlEntry?) {
        self.entries = entries
        table.reloadData()
        if let row = entries.firstIndex(where: { $0 === selected }) {
            table.selectRowIndexes([row], byExtendingSelection: false)
        }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let index = tableColumn.flatMap({ Int($0.identifier.rawValue) }) else { return nil }
        let (text, symbol) = columns[index].value(entries[row])
        let label = NSTextField(labelWithString: text)
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = text
        let stack = NSStackView(views: [label])
        if let symbol, let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            stack.insertArrangedSubview(NSImageView(image: image), at: 0)
        }
        let cell = NSTableCellView()
        cell.textField = label
        cell.fill(with: stack, insets: NSEdgeInsets(top: 0, left: 2, bottom: 0, right: 2))
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = table.selectedRow
        selectionChanged?(entries.indices.contains(row) ? entries[row] : nil)
    }
}
