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

// Upstream DataGridHeader: 12 pt semibold header text that starts where the cell text below it starts.
final class DataGridHeaderCell: NSTableHeaderCell {
    // Upstream cells pad 10 and header buttons 12; one inset keeps header and cell text in one line.
    static let textInset: CGFloat = 12

    override init(textCell string: String) {
        super.init(textCell: string)
        font = .systemFont(ofSize: 12, weight: .semibold)
        // macOS: TextFillColorTertiaryBrush has no theme brush; secondaryLabelColor is the native header colour.
        textColor = .secondaryLabelColor
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func titleRect(forBounds rect: NSRect) -> NSRect {
        // NSTableHeaderCell draws its title 4 pt inside the title rect.
        var rect = rect
        rect.origin.x += Self.textInset - 4
        rect.size.width -= Self.textInset - 4
        return rect
    }

    override func drawingRect(forBounds rect: NSRect) -> NSRect { titleRect(forBounds: rect) }
}
