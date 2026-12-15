// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

// macOS: the WinUI ListView with its drag and drop events -> an NSTableView that accepts dropped file URLs and writes its
// items as file URLs when dragged out.
@MainActor
final class ShelfPane: NSView, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    // Upstream's Files_ActionBinder = Files_ShelfBinder marker: a layout offers Copy, Move and Create link for these drops.
    static let shelfBinderType = NSPasteboard.PasteboardType("local.refiles.shelf-binder")

    private let viewModel: ShelfViewModel
    private let shelfContext: any IShelfContext
    private let table = NSTableView()
    private let emptyShelfContent = NSStackView()
    private let batchActionsButton = NSButton(title: "BatchAction".getLocalizedResource(), target: nil, action: nil)
    private var changes: AnyCancellable?
    var itemFocused: (() -> Void)?

    init(viewModel: ShelfViewModel, shelfContext: any IShelfContext) {
        self.viewModel = viewModel
        self.shelfContext = shelfContext
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Shelf".getLocalizedResource())
        registerForDraggedTypes([.fileURL])

        let title = NSTextField(labelWithString: "Shelf".getLocalizedResource())
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)

        let emptyImage = NSImageView(image: NSImage(systemSymbolName: "tray.2", accessibilityDescription: nil) ?? NSImage())
        emptyImage.symbolConfiguration = .init(pointSize: 32, weight: .light)
        emptyImage.contentTintColor = .tertiaryLabelColor
        let emptyText = NSTextField(wrappingLabelWithString: "EmptyShelfText".getLocalizedResource())
        emptyText.alignment = .center
        emptyText.textColor = .secondaryLabelColor
        emptyText.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        emptyShelfContent.orientation = .vertical
        emptyShelfContent.spacing = 8
        emptyShelfContent.addArrangedSubview(emptyImage)
        emptyShelfContent.addArrangedSubview(emptyText)

        let column = NSTableColumn(identifier: .init("Name"))
        table.addTableColumn(column)
        table.headerView = nil
        // macOS: 36 pt WinUI list rows -> 28 pt sidebar-density rows.
        table.rowHeight = 28
        table.style = .sourceList
        table.backgroundColor = .clear
        table.allowsMultipleSelection = true
        table.dataSource = self
        table.delegate = self
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: true)
        table.setDraggingSourceOperationMask([.copy, .move, .link], forLocal: false)
        table.menu = NSMenu()
        table.menu?.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        let clear = NSButton(title: "ClearItems".getLocalizedResource(), target: self, action: #selector(clearItems))
        for button in [clear, batchActionsButton] {
            button.isBordered = false
            button.contentTintColor = .linkColor
            button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        }
        batchActionsButton.target = self
        batchActionsButton.action = #selector(showBatchFlyout)
        let actions = NSStackView(views: [clear, batchActionsButton])
        actions.orientation = .vertical
        actions.alignment = .leading
        actions.spacing = 4

        let topDivider = Self.divider()
        let bottomDivider = Self.divider()
        for view in [title, topDivider, scroll, emptyShelfContent, bottomDivider, actions] {
            addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 240),
            title.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            topDivider.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 8),
            topDivider.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            topDivider.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            scroll.topAnchor.constraint(equalTo: topDivider.bottomAnchor, constant: 4),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            scroll.bottomAnchor.constraint(equalTo: bottomDivider.topAnchor, constant: -8),
            emptyShelfContent.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            emptyShelfContent.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            emptyShelfContent.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            bottomDivider.leadingAnchor.constraint(equalTo: topDivider.leadingAnchor),
            bottomDivider.trailingAnchor.constraint(equalTo: topDivider.trailingAnchor),
            actions.topAnchor.constraint(equalTo: bottomDivider.bottomAnchor, constant: 8),
            actions.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            actions.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])
        changes = viewModel.changed.sink { [weak self] in self?.reload() }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private static func divider() -> NSBox {
        let divider = NSBox()
        divider.boxType = .custom
        divider.borderWidth = 0
        divider.fillColor = .separatorColor
        divider.heightAnchor.constraint(equalToConstant: 1).isActive = true
        return divider
    }

    override func updateLayer() {
        layer?.backgroundColor = App.brush("App.Theme.InfoPane.BackgroundBrush").cgColor
    }

    override var wantsUpdateLayer: Bool { true }

    // Drop the shelf context's selection when the pane goes away, so its actions don't act on stale items.
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { shelfContext.selectedItems = [] }
        super.viewWillMove(toWindow: newWindow)
    }

    private func reload() {
        table.reloadData()
        emptyShelfContent.isHidden = !viewModel.items.isEmpty
        updateSelection()
    }

    private func updateSelection() {
        let selected = table.selectedRowIndexes.compactMap { viewModel.items.indices.contains($0) ? viewModel.items[$0] : nil }
        batchActionsButton.isHidden = selected.isEmpty
        shelfContext.selectedItems = selected
    }

    @objc private func clearItems() {
        viewModel.clearItems()
    }

    @objc private func showBatchFlyout(_ sender: NSButton) {
        App.commandMenu([.copyItemFromShelf, .cutItemFromShelf, .deleteItemFromShelf])
            .popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    // MARK: Drop into the shelf

    private func draggedPaths(_ info: any NSDraggingInfo) -> [String] {
        (info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
            .map(\.path)
    }

    // Upstream accepts the drop as a link, so the dragged items stay where they are.
    private func shelfDragOver(_ info: any NSDraggingInfo) -> NSDragOperation {
        guard info.draggingSource as? NSTableView !== table, !draggedPaths(info).isEmpty else { return [] }
        return info.draggingSourceOperationMask.contains(.link) ? .link : .generic
    }

    private func shelfDrop(_ info: any NSDraggingInfo) -> Bool {
        let paths = draggedPaths(info)
        guard !paths.isEmpty else { return false }
        viewModel.addItems(paths)
        return true
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { shelfDragOver(sender) }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool { shelfDrop(sender) }

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation dropOperation: NSTableView.DropOperation) -> NSDragOperation {
        tableView.setDropRow(-1, dropOperation: .on)
        return shelfDragOver(info)
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        shelfDrop(info)
    }

    // MARK: List

    func numberOfRows(in tableView: NSTableView) -> Int { viewModel.items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = viewModel.items[row]
        let cell = tableView.makeView(withIdentifier: .init("ShelfItem"), owner: nil) as? NSTableCellView ?? {
            let cell = NSTableCellView()
            cell.identifier = .init("ShelfItem")
            let image = NSImageView()
            let text = NSTextField(labelWithString: "")
            text.lineBreakMode = .byTruncatingMiddle
            cell.imageView = image
            cell.textField = text
            for view in [image, text] {
                cell.addSubview(view)
                view.translatesAutoresizingMaskIntoConstraints = false
            }
            NSLayoutConstraint.activate([
                image.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                image.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                image.widthAnchor.constraint(equalToConstant: 16), image.heightAnchor.constraint(equalToConstant: 16),
                text.leadingAnchor.constraint(equalTo: image.trailingAnchor, constant: 8),
                text.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                text.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
            ])
            return cell
        }()
        cell.imageView?.image = item.icon
        cell.textField?.stringValue = item.name ?? ""
        cell.toolTip = item.path
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        updateSelection()
        itemFocused?()
    }

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        let item = NSPasteboardItem()
        item.setString(URL(fileURLWithPath: viewModel.items[row].path).absoluteString, forType: .fileURL)
        item.setString("", forType: Self.shelfBinderType)
        return item
    }

    // MARK: Context menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let row = table.clickedRow
        guard viewModel.items.indices.contains(row) else { return }
        // If the right-clicked item isn't already part of the selection, select just it.
        if !table.selectedRowIndexes.contains(row) { table.selectRowIndexes([row], byExtendingSelection: false) }
        for item in App.commandMenu([.copyItemFromShelf, .cutItemFromShelf, .deleteItemFromShelf]).items {
            item.menu?.removeItem(item)
            menu.addItem(item)
        }
        menu.addItem(.separator())
        if table.selectedRowIndexes.count == 1 {
            let open = menu.addItem(withTitle: "BaseLayoutItemContextFlyoutOpenParentFolderText".getLocalizedResource(),
                                    action: #selector(viewInFolder(_:)), keyEquivalent: "")
            open.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
            open.representedObject = viewModel.items[row]
            open.target = self
        }
        let remove = menu.addItem(withTitle: "RemoveFromShelf".getLocalizedResource(), action: #selector(removeItem(_:)),
                                  keyEquivalent: "")
        remove.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        remove.representedObject = viewModel.items[row]
        remove.target = self
    }

    // Upstream's ShelfItem.ViewInFolderCommand: opens the item's parent folder in the active pane.
    @objc private func viewInFolder(_ sender: NSMenuItem) {
        guard let item = sender.representedObject as? ShelfItem,
              let page = Ioc.default.getRequiredService(IContentPageContext.self).shellPage else { return }
        page.navigateToPath((item.path as NSString).deletingLastPathComponent)
    }

    @objc private func removeItem(_ sender: NSMenuItem) {
        if let item = sender.representedObject as? ShelfItem { viewModel.removeItem(item) }
    }
}
