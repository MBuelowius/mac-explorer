// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: WinUI DataGridHeader and GridSplitter -> NSTableHeaderView with native resize handles.
@MainActor
final class DataGridHeader: NSTableHeaderView {
    weak var page: DetailsLayoutPage?

    override var isOpaque: Bool { false }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2, let tableView,
           let index = tableView.tableColumns.indices.first(where: { abs(headerRect(ofColumn: $0).maxX - point.x) <= 4 }) {
            page?.autoFitColumn(tableView.tableColumns[index])
            return
        }
        if let shell = page?.associatedInstance { shell.owner?.activate(shell) }
        super.mouseDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? { page?.columnMenu() }
}

// Header text that starts where the cell text below it starts.
// macOS: upstream's 12 pt semibold header text -> the native header cell's font and colour.
final class DataGridHeaderCell: NSTableHeaderCell {
    // Upstream cells pad 10 and header buttons 12; one inset keeps header and cell text in one line.
    static let textInset: CGFloat = 12

    override func titleRect(forBounds rect: NSRect) -> NSRect {
        // NSTableHeaderCell draws its title 4 pt inside the title rect.
        var rect = rect
        rect.origin.x += Self.textInset - 4
        rect.size.width -= Self.textInset - 4
        return rect
    }

    override func drawingRect(forBounds rect: NSRect) -> NSRect { titleRect(forBounds: rect) }
}
