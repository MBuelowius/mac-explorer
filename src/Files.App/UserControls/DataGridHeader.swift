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
