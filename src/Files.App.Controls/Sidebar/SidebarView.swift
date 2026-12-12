// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

public final class SidebarView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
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

    private final class ScaffoldItem: ISidebarItemPresentationModel {
        let text: String
        let image: String?
        let path: String?
        let children: [any ISidebarItemModel]?
        var isExpanded = true

        init(_ text: String, image: String? = nil, path: String? = nil, children: [ScaffoldItem]? = nil) {
            self.text = text
            self.image = image
            self.path = path
            self.children = children
        }

        convenience init(_ item: Item) {
            self.init(item.title, image: item.symbolName, path: item.url.path)
        }

        var iconElement: NSView? {
            guard let image, let symbol = NSImage(systemSymbolName: image, accessibilityDescription: nil) else {
                return nil
            }
            let view = NSImageView(image: symbol)
            view.symbolConfiguration = .init(pointSize: 14, weight: .regular)
            view.contentTintColor = .secondaryLabelColor
            return view
        }
    }

    public var innerContent: NSView {
        didSet {
            oldValue.removeFromSuperview()
            addSubview(innerContent, positioned: .below, relativeTo: pane)
            needsLayout = true
        }
    }
    public var sidebarContent: NSView? { didSet { pane.setSidebarContent(sidebarContent) } }
    public var header: NSView? { didSet { pane.setHeader(header, replacing: oldValue) } }
    public var footer: NSView? { didSet { pane.setFooter(footer, replacing: oldValue) } }
    public var paneBackgroundBrush: NSColor { didSet { updatePane() } }
    public var isPaneOpen = true { didSet { updatePane() } }
    public var openPaneLength: CGFloat { didSet { updatePane() } }
    public var negativeOpenPaneLength: CGFloat { -openPaneLength }
    public var canResizePane = true { didSet { updatePane() } }
    public var useFloatingPaneStyle = true { didSet { updatePane() } }
    public var displayMode: SidebarDisplayMode = .expanded {
        didSet {
            if oldValue != displayMode {
                reloadItems()
                updatePane()
            }
        }
    }
    public var supportsExpansion = true {
        didSet {
            if oldValue != supportsExpansion { reloadItems() }
        }
    }
    public var menuItemsSource: [any ISidebarItemModel] = [] { didSet { reloadItems() } }
    public var selectedItem: (any ISidebarItemModel)? { didSet { revealSelection() } }

    public var hoverToOpenDelay: TimeInterval = 0
    public var hoverToExpandDelay: TimeInterval = 0
    public var itemInvoked: ((ItemInvokedEventArgs) -> Void)?
    public var itemContextInvoked: ((ItemContextInvokedArgs) -> NSMenu?)?
    public var itemExpanded: ((any ISidebarItemModel) -> Void)?
    public var itemDragOver: ((ItemDragOverEventArgs) -> NSDragOperation)?
    public var itemDropped: ((ItemDroppedEventArgs) -> Bool)?
    public var paneLengthChanged: ((CGFloat) -> Void)?
    public var displayModeChanged: ((SidebarDisplayMode) -> Void)?
    public var onLightDismiss: (() -> Void)?

    private let outline = SidebarOutlineView()
    private let pane: SidebarPane
    private let resizer: SidebarResizer
    private let compactFolderLabel: String
    private var restoringExpansion = false
    private var dropItem: (any ISidebarItemModel)?
    private var dropPosition: SidebarItemDropPosition?

    private var dragHoverTasks: [Task<Void, Never>] = []

    public static let reorderPasteboardType = NSPasteboard.PasteboardType("org.filescommunity.sidebar.item")

    public init(
        innerContent: NSView,
        openPaneLength: CGFloat = 240,
        paneBackgroundBrush: NSColor = .clear,
        accessibilityLabel: String = "Sidebar pane",
        resizeAccessibilityLabel: String = "Resize sidebar",
        foldersAccessibilityLabel: String = "Folders"
    ) {
        self.innerContent = innerContent
        self.openPaneLength = openPaneLength
        self.paneBackgroundBrush = paneBackgroundBrush
        self.compactFolderLabel = foldersAccessibilityLabel
        pane = SidebarPane(outline: outline)
        resizer = SidebarResizer(label: resizeAccessibilityLabel)
        super.init(frame: .zero)

        // macOS: WinUI focus visuals and tree keys -> native outline selection, disclosure and keyboard handling.
        outline.headerView = nil
        outline.style = .plain
        outline.focusRingType = .default
        outline.intercellSpacing = .zero
        outline.backgroundColor = .clear
        outline.rowHeight = 32
        outline.indentationPerLevel = 16
        outline.autoresizingMask = [.width]
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.setAccessibilityLabel(accessibilityLabel)
        outline.setAccessibilityRole(.outline)
        outline.dataSource = self
        outline.delegate = self
        outline.sidebar = self
        outline.target = self
        outline.action = #selector(invokeClickedRow(_:))
        outline.selectionHighlightStyle = .none
        outline.draggingDestinationFeedbackStyle = .none
        outline.registerForDraggedTypes([.fileURL, Self.reorderPasteboardType])
        outline.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)

        let column = NSTableColumn(identifier: .init("MenuItemsHost"))
        column.minWidth = 0
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column

        resizer.sidebar = self
        addSubview(innerContent)
        addSubview(pane)
        addSubview(resizer)
        updatePane()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    var visiblePaneWidth: CGFloat {
        displayMode == .compact ? (useFloatingPaneStyle ? 60 : 56) : min(480, max(0, openPaneLength))
    }

    public override func layout() {
        super.layout()
        let floating = useFloatingPaneStyle
        let width = min(visiblePaneWidth, bounds.width)
        let contentX = displayMode == .minimal || !isPaneOpen ? 8 : width + 2
        let left: CGFloat = floating ? 8 : 0
        let bottom: CGFloat = floating ? 8 : 0
        innerContent.frame = NSRect(x: contentX, y: 0, width: max(0, bounds.width - contentX - 8), height: bounds.height)
        pane.frame = NSRect(
            x: left, y: bottom, width: max(0, width - left - (floating ? 2 : 0)),
            height: max(0, bounds.height - bottom)
        )
        resizer.frame = NSRect(x: width, y: 40, width: 4, height: max(0, bounds.height - 100))
    }

    public override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        if displayMode == .minimal, isPaneOpen, let hit, hit.isDescendant(of: innerContent) {
            return self
        }
        return hit
    }

    public override func mouseDown(with event: NSEvent) {
        if displayMode == .minimal, isPaneOpen {
            isPaneOpen = false
            onLightDismiss?()
        } else {
            super.mouseDown(with: event)
        }
    }

    public func setDisplayMode(isMinimal: Bool, isPaneOpen: Bool) {
        displayMode = isMinimal ? .minimal : .expanded
        self.isPaneOpen = isPaneOpen
    }

    public func setMenuItems(home: Item, pinnedTitle: String, pinned: [Item], drivesTitle: String, drives: [Item]) {
        let homeItem = ScaffoldItem(home)
        let pinnedItems = pinned.map(ScaffoldItem.init)
        let driveItems = drives.map(ScaffoldItem.init)
        let selectedPath = selectedItem?.path
        menuItemsSource = [
            homeItem,
            ScaffoldItem(pinnedTitle, image: "pin", children: pinnedItems),
            ScaffoldItem(drivesTitle, image: "externaldrive", children: driveItems)
        ]
        selectedItem = (pinnedItems + driveItems).first { $0.path == selectedPath } ?? homeItem
    }

    public var verticalScrollOffset: CGFloat { pane.scrollViewer.contentView.bounds.minY }

    public func scrollToVerticalOffset(_ offset: CGFloat) {
        let clip = pane.scrollViewer.contentView
        clip.scroll(to: clip.constrainBoundsRect(
            NSRect(origin: NSPoint(x: clip.bounds.minX, y: offset), size: clip.bounds.size)
        ).origin)
        pane.scrollViewer.reflectScrolledClipView(clip)
    }

    public func reloadItems() {
        restoringExpansion = true
        outline.reloadData()
        if supportsExpansion && displayMode != .compact {
            func restore(_ items: [any ISidebarItemModel]) {
                for item in items where item.isExpanded && expandable(item) {
                    outline.expandItem(item)
                    restore(item.children ?? [])
                }
            }
            restore(menuItemsSource)
        }
        restoringExpansion = false
        revealSelection()
    }

    func resizePane(to width: CGFloat) {
        guard width.isFinite else { return }
        let mode: SidebarDisplayMode = width < 200 ? .compact : .expanded
        if mode == .expanded {
            let length = min(width, 480)
            if openPaneLength != length {
                openPaneLength = length
                paneLengthChanged?(length)
            }
        }
        if displayMode != mode {
            displayMode = mode
            displayModeChanged?(mode)
        }
    }

    func toggleCompact() {
        displayMode = displayMode == .compact ? .expanded : .compact
        displayModeChanged?(displayMode)
    }

    private func updatePane() {
        pane.applyChrome(floating: useFloatingPaneStyle, overlay: displayMode == .minimal, brush: paneBackgroundBrush)
        pane.isHidden = !isPaneOpen
        resizer.isHidden = !canResizePane || !isPaneOpen || displayMode == .minimal
        needsLayout = true
    }

    private func expandable(_ item: any ISidebarItemModel) -> Bool {
        item.children?.isEmpty == false || item.hasUnrealizedChildren
    }

    private func children(of item: Any?) -> [any ISidebarItemModel] {
        if let item = item as? any ISidebarItemModel {
            return displayMode == .compact || !supportsExpansion ? [] : (item.children ?? [])
        }
        return menuItemsSource
    }

    public func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        children(of: item).count
    }

    public func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        children(of: item)[index]
    }

    public func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard supportsExpansion, displayMode != .compact, let model = item as? any ISidebarItemModel else {
            return false
        }
        return expandable(model)
    }

    public func outlineView(_ outlineView: NSOutlineView, viewFor column: NSTableColumn?, item: Any) -> NSView? {
        guard let item = item as? any ISidebarItemModel else { return nil }
        let cell = SidebarItem(item: item, displayMode: displayMode)
        cell.gapAbove = sectionGap(before: item)
        cell.accessibilityInvoke = { [weak self, weak item] in
            guard let self, let item else { return }
            self.invoke(row: self.outline.row(forItem: item), event: nil)
        }
        return cell
    }

    public func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        32 + sectionGap(before: item)
    }

    private func sectionGap(before item: Any) -> CGFloat {
        guard displayMode != .compact, let model = item as? any ISidebarItemModel,
              let index = menuItemsSource.firstIndex(where: { $0 === model }), index > 0 else { return 0 }
        let previous = menuItemsSource[index - 1]
        return previous.children == nil || previous.isExpanded ? 12 : 0
    }

    private func refreshSectionGap(after item: any ISidebarItemModel) {
        guard let index = menuItemsSource.firstIndex(where: { $0 === item }), index + 1 < menuItemsSource.count else {
            return
        }
        let next = menuItemsSource[index + 1]
        let row = outline.row(forItem: next)
        guard row >= 0 else { return }
        if let cell = outline.view(atColumn: 0, row: row, makeIfNecessary: false) as? SidebarItem {
            cell.gapAbove = sectionGap(before: next)
        }
        outline.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row))
    }

    public func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let row = SidebarItemRow()
        if let item = item as? any ISidebarItemModel {
            row.setAccessibilityLabel((item as? any ISidebarItemPresentationModel)?.text ?? item.path)
            row.showsSelection = item === visibleSelection
            if item === dropItem { row.dropPosition = dropPosition }
        }
        return row
    }

    public func outlineView(_ outlineView: NSOutlineView, shouldShowOutlineCellForItem item: Any) -> Bool {
        supportsExpansion && displayMode != .compact
    }

    public func outlineViewItemDidExpand(_ notification: Notification) {
        guard let item = notification.userInfo?["NSObject"] as? any ISidebarItemModel else { return }
        item.isExpanded = true
        if !restoringExpansion {
            itemExpanded?(item)
            outline.reloadItem(item, reloadChildren: true)
            refreshSectionGap(after: item)
            revealSelection(syncOutline: false)
        }
    }

    public func outlineViewItemDidCollapse(_ notification: Notification) {
        guard !restoringExpansion, let item = notification.userInfo?["NSObject"] as? any ISidebarItemModel else { return }
        item.isExpanded = false
        refreshSectionGap(after: item)
        revealSelection(syncOutline: false)
    }

    private var visibleSelection: (any ISidebarItemModel)? {
        guard let selectedItem else { return nil }
        if outline.row(forItem: selectedItem) >= 0 { return selectedItem }

        func containsSelection(_ model: any ISidebarItemModel) -> Bool {
            model === selectedItem || model.children?.contains(where: containsSelection) == true
        }
        for row in (0..<outline.numberOfRows).reversed() {
            if let model = outline.item(atRow: row) as? any ISidebarItemModel, containsSelection(model) {
                return model
            }
        }
        return nil
    }

    private func revealSelection(syncOutline: Bool = true) {
        let model = visibleSelection
        if syncOutline {
            if let model {
                let row = outline.row(forItem: model)
                outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            } else {
                outline.deselectAll(nil)
            }
        }
        for row in 0..<outline.numberOfRows {
            guard let view = outline.rowView(atRow: row, makeIfNecessary: false) as? SidebarItemRow,
                  let item = outline.item(atRow: row) as? any ISidebarItemModel else { continue }
            view.showsSelection = item === model
        }
    }

    @objc private func invokeClickedRow(_ sender: NSOutlineView) {
        invoke(row: sender.clickedRow, event: NSApp.currentEvent)
    }

    func invoke(row: Int, event: NSEvent?) {
        guard row >= 0, let model = outline.item(atRow: row) as? any ISidebarItemModel else { return }
        if displayMode == .compact, expandable(model) {
            if model.hasUnrealizedChildren { itemExpanded?(model) }
            let menu = NSMenu(title: (model as? any ISidebarItemPresentationModel)?.text ?? compactFolderLabel)
            menu.autoenablesItems = false
            if model.isLeafWithChildren { appendCompactItem(model, to: menu, includesChildren: false) }
            for child in model.children ?? [] { appendCompactItem(child, to: menu) }
            let frame = outline.rect(ofRow: row)
            menu.popUp(positioning: nil, at: NSPoint(x: frame.maxX, y: frame.minY), in: outline)
        } else if model.isGroupHeader {
            guard supportsExpansion, expandable(model) else { return }
            if outline.isItemExpanded(model) { outline.collapseItem(model) } else { outline.expandItem(model) }
        } else {
            selectAndInvoke(model, event: event)
        }
    }

    private func appendCompactItem(_ model: any ISidebarItemModel, to menu: NSMenu, includesChildren: Bool = true) {
        let title = (model as? any ISidebarItemPresentationModel)?.text ?? model.path ?? compactFolderLabel
        let entry = NSMenuItem(title: title, action: #selector(invokeCompactItem(_:)), keyEquivalent: "")
        entry.target = self
        entry.representedObject = model
        if includesChildren, model.children?.isEmpty == false {
            let submenu = NSMenu(title: title)
            submenu.autoenablesItems = false
            if model.isLeafWithChildren { appendCompactItem(model, to: submenu, includesChildren: false) }
            for child in model.children ?? [] { appendCompactItem(child, to: submenu) }
            entry.submenu = submenu
        }
        menu.addItem(entry)
    }

    @objc private func invokeCompactItem(_ sender: NSMenuItem) {
        guard let model = sender.representedObject as? any ISidebarItemModel else { return }
        selectAndInvoke(model, event: NSApp.currentEvent)
    }

    private func selectAndInvoke(_ model: any ISidebarItemModel, event: NSEvent?) {
        selectedItem = model
        itemInvoked?(.init(item: model, pointerEvent: event))
    }

    func contextMenu(at point: NSPoint) -> NSMenu? {
        let row = outline.row(at: point)
        let item = row >= 0 ? outline.item(atRow: row) as? any ISidebarItemModel : nil
        return itemContextInvoked?(.init(item: item, position: convert(point, from: outline)))
    }

    public func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> (any NSPasteboardWriting)? {
        guard let model = item as? any ISidebarItemModel, let path = model.path, path.hasPrefix("/") else {
            return nil
        }
        let entry = NSPasteboardItem()
        entry.setString(URL(fileURLWithPath: path).absoluteString, forType: .fileURL)
        if model.canReorder { entry.setString(path, forType: Self.reorderPasteboardType) }
        return entry
    }

    private func dropArgs(_ info: any NSDraggingInfo) -> ItemDragOverEventArgs? {
        let point = outline.convert(info.draggingLocation, from: nil)
        let row = outline.row(at: point)
        guard row >= 0, let model = outline.item(atRow: row) as? any ISidebarItemModel else { return nil }
        let rect = outline.rect(ofRow: row)
        let height: CGFloat = 32
        let offset = point.y - rect.maxY + height
        let edge = height / 4
        let position: SidebarItemDropPosition = offset < edge ? .top : offset > height - edge ? .bottom : .center
        return .init(dropTarget: model, droppedItem: info.draggingPasteboard, dropPosition: position, rawEvent: info)
    }

    public func outlineView(
        _ outlineView: NSOutlineView, validateDrop info: any NSDraggingInfo,
        proposedItem item: Any?, proposedChildIndex index: Int
    ) -> NSDragOperation {
        guard let args = dropArgs(info), let operation = itemDragOver?(args), !operation.isEmpty else {
            clearDropFeedback()
            return []
        }
        guard dropItem !== args.dropTarget || dropPosition != args.dropPosition else { return operation }
        clearDropFeedback()
        dropItem = args.dropTarget
        dropPosition = args.dropPosition
        let row = outline.row(forItem: args.dropTarget)
        if row >= 0, let view = outline.rowView(atRow: row, makeIfNecessary: false) as? SidebarItemRow {
            view.dropPosition = args.dropPosition
        }
        if args.dropPosition == .center { scheduleDragHover(for: args.dropTarget) }
        return operation
    }

    private func scheduleDragHover(for item: any ISidebarItemModel) {
        for (delay, expand) in [(hoverToOpenDelay, false), (hoverToExpandDelay, true)] where delay.isFinite && delay > 0 {
            let task = Task { @MainActor [weak self, weak item] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, let item, self.dropItem === item, self.dropPosition == .center else { return }
                if expand {
                    if self.displayMode != .compact, self.supportsExpansion, self.expandable(item) {
                        self.outline.expandItem(item)
                    }
                } else if !item.isGroupHeader, self.selectedItem !== item {
                    self.selectAndInvoke(item, event: nil)
                }
            }
            dragHoverTasks.append(task)
        }
    }

    public func outlineView(
        _ outlineView: NSOutlineView, acceptDrop info: any NSDraggingInfo, item: Any?, childIndex index: Int
    ) -> Bool {
        defer { clearDropFeedback() }
        guard let args = dropArgs(info) else { return false }
        return itemDropped?(args) ?? false
    }

    func clearDropFeedback() {
        dragHoverTasks.forEach { $0.cancel() }
        dragHoverTasks.removeAll()
        if let dropItem {
            let row = outline.row(forItem: dropItem)
            if row >= 0, let view = outline.rowView(atRow: row, makeIfNecessary: false) as? SidebarItemRow {
                view.dropPosition = nil
            }
        }
        dropItem = nil
        dropPosition = nil
    }
}

private final class SidebarOutlineView: NSOutlineView {
    weak var sidebar: SidebarView?

    override func mouseDown(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        let view = row >= 0 ? rowView(atRow: row, makeIfNecessary: false) as? SidebarItemRow : nil
        view?.isPressed = true
        view?.displayIfNeeded()
        super.mouseDown(with: event)
        view?.isPressed = false
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 49, 76:
            sidebar?.invoke(row: selectedRow, event: event)
        case 53 where sidebar?.displayMode == .minimal && sidebar?.isPaneOpen == true:
            sidebar?.isPaneOpen = false
            sidebar?.onLightDismiss?()
        default:
            super.keyDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        sidebar?.contextMenu(at: convert(event.locationInWindow, from: nil))
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        super.draggingExited(sender)
        sidebar?.clearDropFeedback()
    }

    override func draggingEnded(_ sender: any NSDraggingInfo) {
        super.draggingEnded(sender)
        sidebar?.clearDropFeedback()
    }
}
