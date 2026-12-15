// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

public final class SidebarView: NSView, NSOutlineViewDataSource, NSOutlineViewDelegate {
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
        // macOS: WinUI's NavigationView look -> an AppKit source list, which brings the sidebar row height for the
        // System Settings icon size, native indentation and disclosure, and the sidebar selection. Section headers
        // stay ordinary rows, not group rows, so they keep upstream's icon and an always-visible disclosure.
        outline.style = .sourceList
        outline.rowSizeStyle = .default
        // macOS: no ring around the whole sidebar, as in Finder; the selection's emphasis shows keyboard focus.
        outline.focusRingType = .none
        outline.backgroundColor = .clear
        outline.autoresizingMask = [.width]
        outline.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        outline.setAccessibilityLabel(accessibilityLabel)
        outline.setAccessibilityRole(.outline)
        outline.dataSource = self
        outline.delegate = self
        outline.sidebar = self
        outline.target = self
        outline.action = #selector(invokeClickedRow(_:))
        outline.draggingDestinationFeedbackStyle = .none
        outline.registerForDraggedTypes([.fileURL, Self.reorderPasteboardType])
        outline.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        outline.setDraggingSourceOperationMask(.copy, forLocal: false)

        let column = NSTableColumn(identifier: .init("MenuItemsHost"))
        column.minWidth = 0
        // The default 100 pt width would hold the outline wider than a pane that opens compact; autoresizing widens it.
        column.width = 0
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
        let width = min(visiblePaneWidth, bounds.width)
        let contentX = displayMode == .minimal || !isPaneOpen ? 8 : width + 2
        // The minimal-mode overlay floats even over a docked pane.
        let inset: CGFloat = useFloatingPaneStyle || displayMode == .minimal ? 8 : 0
        innerContent.frame = NSRect(x: contentX, y: 0, width: max(0, bounds.width - contentX - 8), height: bounds.height)
        pane.frame = NSRect(
            x: inset, y: inset, width: max(0, width - inset - (inset > 0 ? 2 : 0)),
            height: max(0, bounds.height - inset)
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
        cell.accessibilityInvoke = { [weak self, weak item] in
            guard let self, let item else { return }
            self.invoke(row: self.outline.row(forItem: item), event: nil)
        }
        return cell
    }

    // The system row height for the sidebar icon size, plus upstream's 12 pt gap above a section.
    public func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        outlineView.rowHeight + sectionGap(before: item)
    }

    func sectionGap(before item: Any?) -> CGFloat {
        guard displayMode != .compact, let model = item as? any ISidebarItemModel,
              let index = menuItemsSource.firstIndex(where: { $0 === model }), index > 0 else { return 0 }
        let previous = menuItemsSource[index - 1]
        return previous.children == nil || previous.isExpanded ? 12 : 0
    }

    private func refreshSectionGap(after item: any ISidebarItemModel) {
        guard let index = menuItemsSource.firstIndex(where: { $0 === item }), index + 1 < menuItemsSource.count else {
            return
        }
        let row = outline.row(forItem: menuItemsSource[index + 1])
        guard row >= 0 else { return }
        outline.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row))
        // The row view places its disclosure button once; let it move with the new gap.
        outline.rowView(atRow: row, makeIfNecessary: false)?.needsLayout = true
    }

    // A click on a section header only toggles it, as upstream; only the keyboard cursor may land there.
    public func outlineView(_ outlineView: NSOutlineView, shouldSelectItem item: Any) -> Bool {
        (item as? any ISidebarItemModel)?.isGroupHeader != true || NSApp.currentEvent?.type == .keyDown
    }

    public func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        let row = SidebarItemRow()
        if let item = item as? any ISidebarItemModel {
            row.setAccessibilityLabel((item as? any ISidebarItemPresentationModel)?.text ?? item.path)
            if item === dropItem { row.dropPosition = dropPosition }
        }
        return row
    }

    public func outlineViewItemDidExpand(_ notification: Notification) {
        guard let item = notification.userInfo?["NSObject"] as? any ISidebarItemModel else { return }
        item.isExpanded = true
        if !restoringExpansion {
            itemExpanded?(item)
            // reloadItem re-expands the item and posts did-expand again; without the flag this handler recurses.
            restoringExpansion = true
            outline.reloadItem(item, reloadChildren: true)
            restoringExpansion = false
            refreshSectionGap(after: item)
            // A keyboard user's cursor on the header stays put; an empty selection gets the shown page back.
            if outline.selectedRow < 0 { revealSelection() }
        }
    }

    public func outlineViewItemDidCollapse(_ notification: Notification) {
        guard !restoringExpansion, let item = notification.userInfo?["NSObject"] as? any ISidebarItemModel else { return }
        item.isExpanded = false
        refreshSectionGap(after: item)
        if outline.selectedRow < 0 { revealSelection() }
    }

    private var visibleSelection: (any ISidebarItemModel)? {
        guard let selectedItem else { return nil }
        if outline.row(forItem: selectedItem) >= 0 { return selectedItem }

        func containsSelection(_ model: any ISidebarItemModel) -> Bool {
            model === selectedItem || model.children?.contains(where: containsSelection) == true
        }
        // Upstream never selects a section header; only the compact pane, which hides children, marks the section.
        for row in (0..<outline.numberOfRows).reversed() {
            if let model = outline.item(atRow: row) as? any ISidebarItemModel,
               !model.isGroupHeader || displayMode == .compact, containsSelection(model) {
                return model
            }
        }
        return nil
    }

    func revealSelection() {
        if let model = visibleSelection {
            outline.selectRowIndexes(IndexSet(integer: outline.row(forItem: model)), byExtendingSelection: false)
        } else {
            outline.deselectAll(nil)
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
        let height = rect.height
        let offset = point.y - rect.minY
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

    // macOS: the compact pane has no disclosure, so its icon cells take the whole column instead of starting after
    // the source list's reserved disclosure space, which would push them off centre.
    // The section gap sits above the cell and its disclosure, which keep the system row height.
    override func frameOfCell(atColumn column: Int, row: Int) -> NSRect {
        var frame = super.frameOfCell(atColumn: column, row: row)
        let gap = sidebar?.sectionGap(before: item(atRow: row)) ?? 0
        frame.origin.y += gap
        frame.size.height -= gap
        guard sidebar?.displayMode == .compact else { return frame }
        let columnFrame = rect(ofColumn: column)
        return NSRect(x: columnFrame.minX, y: frame.minY, width: columnFrame.width, height: frame.height)
    }

    override func frameOfOutlineCell(atRow row: Int) -> NSRect {
        var frame = super.frameOfOutlineCell(atRow: row)
        frame.origin.y += (sidebar?.sectionGap(before: item(atRow: row)) ?? 0) / 2
        return frame
    }

    // macOS: arrow keys move the native selection ahead of Return, as upstream's focus visual did; once focus
    // leaves, the highlight returns to the page that is actually shown.
    override func resignFirstResponder() -> Bool {
        let resigned = super.resignFirstResponder()
        if resigned { sidebar?.revealSelection() }
        return resigned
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
