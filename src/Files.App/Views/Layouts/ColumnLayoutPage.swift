// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

// macOS: WinUI per-blade ListView -> a native table in each column.
@MainActor
final class ColumnLayoutPage: BaseGroupableLayoutPage {
    private var changes: AnyCancellable?
    weak var columnsOwner: ColumnsLayoutPage?
    var openedFolder: String? {
        didSet { if oldValue != openedFolder { reloadItems() } }
    }

    private var zoomSize = ColumnsViewSizeKind.small.rawValue

    override var rowHeight: CGFloat { LayoutSizeKindHelper.rowHeight(zoomSize) }
    override var itemIconSize: CGFloat { LayoutSizeKindHelper.getIconSize(.columns, size: zoomSize) }
    override var supportsSelectionCheckboxes: Bool { false }

    override init(_ arguments: BaseShellPage.NavigationArguments) {
        super.init(arguments)
        zoomSize = folderViewSettings.size(.columns)
        let name = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("Name"))
        name.resizingMask = .autoresizingMask
        table.addTableColumn(name)
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        installTable()
        changes = folderViewSettings.changes(matching: { $0 == LayoutZoom.columns.rawValue }, read: { $0.size(.columns) })
            .sink { [weak self] size in
                self?.zoomSize = size
                self?.reloadItems()
            }
        reloadItems()
    }

    override func tableCell(for item: ListedItem, column: NSTableColumn?) -> NSView? {
        guard let stack = super.tableCell(for: item, column: column) as? NSStackView else { return nil }
        if item.isFolder && !item.isPackage {
            let arrow = NSImageView()
            // macOS: WinUI column expansion glyph -> an AppKit disclosure symbol.
            arrow.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)
            arrow.contentTintColor = item.itemPath == openedFolder ? .controlAccentColor : .secondaryLabelColor
            arrow.widthAnchor.constraint(equalToConstant: 12).isActive = true
            stack.addArrangedSubview(arrow)
        }
        return stack
    }

    var preferredColumnWidth: CGFloat {
        let font = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let width = (associatedInstance?.listedItems ?? []).map {
            (($0.name ?? "") as NSString).size(withAttributes: [.font: font]).width
        }.max()
        // The inset table style adds 10 pt on each side of the row.
        return width.map { ceil($0 + itemIconSize + 70) } ?? 200
    }

    override func itemClicked(_ row: Int, event: NSEvent) {
        guard let item = item(at: row), event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty else {
            super.itemClicked(row, event: event)
            return
        }
        if item.isFolder && !item.isPackage {
            if event.clickCount == 2 || commandsViewModel.folders.openFoldersInColumnsViewWithSingleClick == .always {
                if commandsViewModel.folders.openFoldersInNewTab && event.clickCount == 2 {
                    commandsViewModel.openSelection()
                } else {
                    columnsOwner?.open(item, from: self, focus: event.clickCount == 2)
                }
            } else if item.itemPath != openedFolder {
                columnsOwner?.closeColumns(after: self)
            }
        } else {
            columnsOwner?.closeColumns(after: self)
            super.itemClicked(row, event: event)
        }
    }

    override func handleKeyDown(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .shift, .control, .option]).isEmpty else {
            return super.handleKeyDown(event)
        }
        if event.keyCode == 123 {
            columnsOwner?.focusPreviousColumn(from: self)
            return true
        }
        if event.keyCode == 124, selectedItems.count == 1, let item = selectedItems.first,
           item.isFolder, !item.isPackage {
            columnsOwner?.open(item, from: self, focus: true)
            return true
        }
        return super.handleKeyDown(event)
    }
}
