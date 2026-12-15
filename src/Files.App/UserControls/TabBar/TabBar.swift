// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls

@MainActor
final class TabBar: BaseTabBar, NSMenuDelegate, NSDraggingSource {
    // TabView_themeresources.xaml: TabViewItemMinWidth, TabViewItemMaxWidth, OverlayCornerRadius.
    nonisolated static let tabMinWidth: CGFloat = 100
    nonisolated static let tabMaxWidth: CGFloat = 240
    private static let cornerRadius: CGFloat = 8
    // TabViewItem.UpdateTabGeometry: the selected tab curves out by 4 at both bottom corners.
    private static let flare: CGFloat = 4
    // macOS: upstream's title-bar row (TabView's 10 px top margin over 32 px tabs) -> 40 pt, the height of the
    // unified-compact title bar MainWindow uses, so the traffic lights, tab content and buttons share one centre line.
    nonisolated static let height: CGFloat = 40
    // macOS: TabView's top margin -> the gap left above each tab; content still centres on the strip, not the tab.
    private static let topGap: CGFloat = 6
    // macOS: the caption and leading icon column -> room for the unified-compact traffic lights, which end at 72 pt.
    private static let trafficLightsInset: CGFloat = 80
    // macOS: UpdateTitleBarInsets reserves the caption inset + 40 (138 without one); with no caption
    // buttons on the right, 40 still leaves room to grab the window.
    private static let dragAreaWidth: CGFloat = 40
    // macOS: upstream's 30 px add button -> 32 pt square, scaled with the taller strip.
    private static let addButtonWidth: CGFloat = 32

    // TabView.UpdateTabWidths with the default TabWidthMode Equal.
    nonisolated static func equalTabWidth(available: CGFloat, count: Int) -> CGFloat {
        guard count > 0 else { return tabMaxWidth }
        return min(max((available / CGFloat(count)).rounded(.down), tabMinWidth), tabMaxWidth)
    }

    // TabView.SetTabSeparatorOpacity and TabViewItem.HideLeftAdjacentTabSeparator: a tab's trailing
    // divider hides when it or its right neighbour is selected or under the pointer.
    nonisolated static func showsSeparator(at index: Int, selected: Int?, hovered: Int?) -> Bool {
        ![selected, hovered].contains { (other: Int?) in other == index || other == index + 1 }
    }

    // macOS: TabPathIdentifier on the DataPackage -> a private pasteboard type holding the serialized TabBarItemParameter.
    nonisolated static let tabPasteboardType = NSPasteboard.PasteboardType("local.mac-explorer.app.tab")
    // macOS: TabDropHandledIdentifier in LocalSettings -> a static, since every window lives in this process.
    private static var tabDropHandled = false

    // TabView_TabStripDrop: before the first tab whose right edge is past the pointer, otherwise at the end.
    nonisolated static func dropIndex(at x: CGFloat, tabMaxX: [CGFloat]) -> Int {
        tabMaxX.firstIndex { x < $0 } ?? tabMaxX.count
    }

    // TabView_TabDroppedOutside keeps the only tab, and a tab dragged under 100 px in under a second.
    nonisolated static func tearsOff(tabCount: Int, distance: CGFloat, duration: TimeInterval) -> Bool {
        tabCount > 1 && (duration >= 1 || distance >= 100)
    }

    // Draws TabViewItem's selected path, hover fill, separators and bottom line behind the headers.
    private final class Strip: NSStackView {
        var selectedIndex: Int? { didSet { needsDisplay = true } }
        var hoveredIndex: Int? { didSet { needsDisplay = true } }
        var dropIndex: Int? { didSet { needsDisplay = true } }
        var wheel: ((_ up: Bool) -> Void)?

        // TabView_PointerWheelChanged: the mouse wheel steps through tabs.
        // macOS: only a notched wheel; trackpads and horizontal wheels keep scrolling the strip.
        override func scrollWheel(with event: NSEvent) {
            guard !event.hasPreciseScrollingDeltas, event.scrollingDeltaY != 0, let wheel else { return super.scrollWheel(with: event) }
            wheel((event.isDirectionInvertedFromDevice ? -event.scrollingDeltaY : event.scrollingDeltaY) > 0)
        }

        override func draw(_ dirtyRect: NSRect) {
            let tabs = arrangedSubviews.map(\.frame)
            let selected = selectedIndex.flatMap { tabs.indices.contains($0) ? tabs[$0] : nil }
            // BottomBorderLine under unselected tabs, interrupted by the selected tab and its flares;
            // TabBar draws the rest of the line outside the strip.
            // macOS: CardStrokeColorDefault, DividerStrokeColorDefault and the header hex brushes -> semantic colours,
            // which follow Increase Contrast and the window's appearance.
            NSColor.separatorColor.setFill()
            let gap = selected.map { ($0.minX - TabBar.flare, $0.maxX + TabBar.flare) } ?? (bounds.maxX, bounds.maxX)
            NSRect(x: 0, y: 0, width: gap.0, height: 1).fill(using: .sourceOver)
            NSRect(x: gap.1, y: 0, width: bounds.maxX - gap.1, height: 1).fill(using: .sourceOver)
            for index in tabs.indices where TabBar.showsSeparator(at: index, selected: selectedIndex, hovered: hoveredIndex) {
                // TabViewItemSeparatorMargin 0,8,0,8.
                NSRect(x: tabs[index].maxX - 1, y: tabs[index].minY + 8, width: 1, height: tabs[index].height - 16).fill(using: .sourceOver)
            }
            if let hoveredIndex, hoveredIndex != selectedIndex, tabs.indices.contains(hoveredIndex) {
                NSColor.quaternarySystemFill.setFill()
                Self.tabShape(tabs[hoveredIndex], flare: 0).fill()
            }
            if let selected {
                // macOS: the selected tab takes the navigation row's window background, so the two read as one surface.
                NSColor.windowBackgroundColor.setFill()
                Self.tabShape(selected, flare: TabBar.flare).fill()
                if let color = Ioc.default.getRequiredService(IResourcesService.self).customColor(for: "TabViewItemHeaderBackgroundSelected") {
                    color.setFill()
                    Self.tabShape(selected, flare: TabBar.flare).fill()
                }
            }
            // macOS: TabView's insertion gap for a tab from another window -> a 2 pt accent bar at the insertion point.
            if let dropIndex, let last = tabs.last {
                let x = tabs.indices.contains(dropIndex) ? tabs[dropIndex].minX : last.maxX
                NSColor.controlAccentColor.setFill()
                NSRect(x: x - 1, y: 6, width: 2, height: bounds.height - 12).fill()
            }
        }

        // TabViewItem.UpdateTabGeometry; with no flare it is the hover fill's top-rounded TabContainer.
        private static func tabShape(_ rect: NSRect, flare f: CGFloat) -> NSBezierPath {
            let r = TabBar.cornerRadius
            let left = rect.minX, right = rect.maxX, top = rect.maxY - TabBar.topGap, bottom = rect.minY
            let path = NSBezierPath()
            path.move(to: NSPoint(x: left - f, y: bottom))
            path.appendArc(from: NSPoint(x: left, y: bottom), to: NSPoint(x: left, y: bottom + f), radius: f)
            path.appendArc(from: NSPoint(x: left, y: top), to: NSPoint(x: right, y: top), radius: r)
            path.appendArc(from: NSPoint(x: right, y: top), to: NSPoint(x: right, y: bottom), radius: r)
            path.appendArc(from: NSPoint(x: right, y: bottom), to: NSPoint(x: right + f, y: bottom), radius: f)
            path.close()
            return path
        }
    }

    // macOS: TabViewItem -> a plain view that selects on click, so the strip owns the hover and selected fills.
    private final class Header: NSView {
        let icon = NSImageView()
        let themedIcon = ThemedIcon()
        let title = NSTextField(labelWithString: "")
        let close = ToolbarButton(label: "CloseTab".getLocalizedResource())
        lazy var width = widthAnchor.constraint(equalToConstant: TabBar.tabMaxWidth)
        weak var item: TabBarItem?
        var select: (() -> Void)?
        var drag: ((NSEvent) -> Void)?
        private var mouseDownLocation: NSPoint?
        var hover: ((Bool) -> Void)?
        var isSelected = false {
            didSet {
                // TabViewItemHeaderForegroundSelected and SemiBold on the selected tab.
                // macOS: WinUI's 12 px header text -> 13 pt, the AppKit system size; TextFillColorPrimary and
                // TextFillColorSecondary -> label colours, which follow the system contrast setting.
                title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: isSelected ? .semibold : .regular)
                title.textColor = isSelected ? .labelColor : .secondaryLabelColor
                setAccessibilityValue(isSelected)
            }
        }

        init() {
            super.init(frame: .zero)
            // macOS: WinUI's Segoe close glyph -> the AppKit xmark symbol.
            close.iconImage = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
            close.showsLabel = false
            close.iconSize = 11
            title.lineBreakMode = .byTruncatingTail
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            themedIcon.iconSize = 16
            for view in [icon, themedIcon, title, close] {
                addSubview(view)
                view.translatesAutoresizingMaskIntoConstraints = false
            }
            // TabViewItemHeaderPadding 8,3,4,3, icon 16 with margin 0,0,10,0, close button 32x24 with margin 4,0,0,0.
            // macOS: the close button shrinks to 24x20 so its hover fill stays inside the tab below the top gap.
            NSLayoutConstraint.activate([
                width,
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 16),
                icon.heightAnchor.constraint(equalToConstant: 16),
                themedIcon.centerXAnchor.constraint(equalTo: icon.centerXAnchor),
                themedIcon.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
                title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 10),
                title.centerYAnchor.constraint(equalTo: centerYAnchor),
                close.leadingAnchor.constraint(equalTo: title.trailingAnchor, constant: 4),
                close.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                close.centerYAnchor.constraint(equalTo: centerYAnchor),
                close.widthAnchor.constraint(equalToConstant: 24),
                close.heightAnchor.constraint(equalToConstant: 20)
            ])
            setAccessibilityElement(true)
            setAccessibilityRole(.radioButton)
            isSelected = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.inVisibleRect, .mouseEnteredAndExited, .activeAlways], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { hover?(true) }
        override func mouseExited(with event: NSEvent) { hover?(false) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        // A transparent title-bar view would otherwise drag the window instead of the tab.
        override var mouseDownCanMoveWindow: Bool { false }
        // Selecting on mouse down keeps the click away from TabBar's window drag.
        override func mouseDown(with event: NSEvent) {
            mouseDownLocation = event.locationInWindow
            select?()
        }

        // macOS: TabView's drag threshold -> the session starts once the pointer is 4 pt from the press.
        override func mouseDragged(with event: NSEvent) {
            guard let start = mouseDownLocation,
                  hypot(event.locationInWindow.x - start.x, event.locationInWindow.y - start.y) >= 4 else { return }
            mouseDownLocation = nil
            drag?(event)
        }

        override func mouseUp(with event: NSEvent) { mouseDownLocation = nil }

        // TabViewItem closes on a middle-button release.
        override func otherMouseUp(with event: NSEvent) {
            if event.buttonNumber == 2 { close.performClick(nil) } else { super.otherMouseUp(with: event) }
        }

        override var acceptsFirstResponder: Bool { true }
        override var canBecomeKeyView: Bool { NSApp.isFullKeyboardAccessEnabled }
        override var focusRingMaskBounds: NSRect { bounds }
        override func drawFocusRingMask() { bounds.fill() }

        override func keyDown(with event: NSEvent) {
            if event.charactersIgnoringModifiers == " " || event.keyCode == 36 { select?() } else { super.keyDown(with: event) }
        }

        override func accessibilityPerformPress() -> Bool {
            select?()
            return true
        }
    }

    private let content = NSView()
    private let scroll = NSScrollView()
    private let stack = Strip()
    private let addButton = ToolbarButton(label: "NewTab".getLocalizedResource(), themedIcon: nil)
    private let actionsButton = ToolbarFlyoutButton(label: "TabActions".getLocalizedResource(), themedIcon: "App.ThemedIcons.Panes.Single")
    private let appearanceSettings = Ioc.default.getRequiredService(IAppearanceSettingsService.self)
    private var rows: [ObjectIdentifier: Header] = [:]
    private var dragged: (item: TabBarItem, index: Int, start: NSPoint, time: Date)?
    private var actionsWidth: NSLayoutConstraint?
    private var scrollsToSelection = false
    private var changes: Set<AnyCancellable> = []

    init() {
        super.init(frame: .zero)
        // macOS: WinUI TabView header and flyouts -> a transparent title-bar row over the window base,
        // native focus rings and NSMenu. No glass: the selected tab must render like the navigation row below it.
        fill(with: content)

        actionsButton.showsLabel = false
        addButton.showsLabel = false
        // macOS: WinUI's Segoe plus glyph -> its AppKit symbol equivalent.
        addButton.iconImage = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        addButton.iconSize = 12
        addButton.click = { [weak self] in
            guard let self else { return }
            App.execute(commands.newTab, in: window)
        }
        actionsButton.flyout = { [weak self] in self?.tabActionsMenu() }
        stack.wheel = { [weak self] up in
            guard let self, let index = currentTabIndex else { return }
            let next = up != general.reverseTabScrollDirection
            Task { await self.selectTab(at: index + (next ? 1 : -1)) }
        }

        scroll.drawsBackground = false
        // ponytail: no overflow scroll buttons as in WinUI; trackpad, shift-wheel and selection scroll the strip.
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.verticalScrollElasticity = .none
        // The strip sits under the transparent title bar; a title-bar content inset would lift the tabs off the row below.
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = stack
        stack.orientation = .horizontal
        stack.spacing = 0
        stack.alignment = .height
        // Room for the selected tab's flares at either end of the strip.
        stack.edgeInsets = NSEdgeInsets(top: 0, left: Self.flare, bottom: 0, right: Self.flare)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [actionsButton, scroll, addButton] {
            content.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }

        NSLayoutConstraint.activate([
            actionsButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.trafficLightsInset),
            scroll.leadingAnchor.constraint(equalTo: actionsButton.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            addButton.leadingAnchor.constraint(equalTo: scroll.trailingAnchor),
            addButton.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -Self.dragAreaWidth),
            addButton.widthAnchor.constraint(equalToConstant: Self.addButtonWidth),
            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.heightAnchor)
        ])
        // TabStripHeader and TabStripFooter buttons are 30 high, aligned with the tabs.
        // macOS: 32, TabViewItemMinHeight, so they keep upstream's proportion to the taller strip.
        for button in [addButton, actionsButton] {
            button.heightAnchor.constraint(equalToConstant: 32).isActive = true
            button.centerYAnchor.constraint(equalTo: scroll.centerYAnchor).isActive = true
        }
        let actionsWidth = actionsButton.widthAnchor.constraint(equalToConstant: 40)
        actionsWidth.isActive = true
        self.actionsWidth = actionsWidth
        // Below windowSizeStayPut, so an overflowing strip scrolls instead of widening the window.
        let width = scroll.widthAnchor.constraint(equalTo: stack.widthAnchor)
        width.priority = .defaultLow
        width.isActive = true

        propertyChanged.sink { [weak self] key in
            switch key {
            case "items": self?.reloadTabs()
            case "currentTabIndex", "tabHeader": self?.updateTabs()
            default: break
            }
        }.store(in: &changes)
        appearanceSettings.propertyChanged.sink { [weak self] _ in self?.updateTabs() }.store(in: &changes)
        Ioc.default.getRequiredService(IResourcesService.self).resourcesChanged
            .sink { [weak self] in self?.stack.needsDisplay = true }.store(in: &changes)
        // macOS: the whole bar takes tab drops, so a drop past the last tab appends it. File drags are not registered here.
        registerForDraggedTypes([Self.tabPasteboardType])
        updateTabs()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func layout() {
        let leading = Self.trafficLightsInset + (actionsWidth?.constant ?? 0)
        let available = bounds.width - leading - Self.addButtonWidth - Self.dragAreaWidth - 2 * Self.flare
        let tabWidth = Self.equalTabWidth(available: available, count: rows.count)
        for header in rows.values where header.width.constant != tabWidth { header.width.constant = tabWidth }
        super.layout()
        needsDisplay = true
        if scrollsToSelection, let current = currentTab, let header = rows[ObjectIdentifier(current)] {
            scrollsToSelection = false
            stack.layoutSubtreeIfNeeded()
            stack.scrollToVisible(header.frame.insetBy(dx: -Self.flare, dy: 0))
        }
    }

    private func reloadTabs() {
        // Headers survive a reorder, so a tab dragged along the strip keeps the view its drag session started from.
        let previous = rows
        rows.removeAll(keepingCapacity: true)
        stack.hoveredIndex = nil
        stack.arrangedSubviews.forEach(stack.removeArrangedSubview)
        for item in items {
            let header = previous[ObjectIdentifier(item)].flatMap { $0.item === item ? $0 : nil } ?? makeHeader(for: item)
            stack.addArrangedSubview(header)
            rows[ObjectIdentifier(item)] = header
        }
        // Reordering arranged views leaves subview order, which VoiceOver and the key-view loop follow, and closed tabs' headers.
        stack.subviews = stack.arrangedSubviews
        needsLayout = true
        updateTabs()
    }

    private func makeHeader(for item: TabBarItem) -> Header {
        let header = Header()
        header.item = item
        header.select = { [weak self, weak item] in
            guard let self, let index = self.items.firstIndex(where: { $0 === item }) else { return }
            Task { await self.selectTab(at: index) }
        }
        header.hover = { [weak self, weak header] inside in
            guard let self, let header else { return }
            let index = self.stack.arrangedSubviews.firstIndex(of: header)
            if inside { self.stack.hoveredIndex = index } else if self.stack.hoveredIndex == index { self.stack.hoveredIndex = nil }
        }
        header.close.click = { [weak self, weak item] in if let item { self?.closeTab(item) } }
        header.drag = { [weak self, weak item, weak header] event in
            guard let self, let item, let header else { return }
            beginDrag(item, from: header, event: event)
        }
        let menu = App.commandMenu([
            .newTab, .duplicateSelectedTab, .none, .closeTabsToTheLeftSelected, .closeTabsToTheRightSelected,
            .closeOtherTabsSelected, .none, .reopenClosedTab
        ], prepare: { [weak self, weak item] in
            self?.setContextTab(item)
            return { [weak self] in self?.setContextTab(nil) }
        })
        menu.delegate = self
        header.menu = menu
        header.close.menu = menu
        return header
    }

    private func updateTabs() {
        actionsButton.isHidden = !appearanceSettings.showTabActions
        actionsWidth?.constant = appearanceSettings.showTabActions ? 40 : 0
        for item in items {
            guard let header = rows[ObjectIdentifier(item)] else { continue }
            header.title.stringValue = item.header ?? ""
            header.setAccessibilityLabel(item.header)
            if item.path == "Home" {
                header.icon.image = SidebarSectionIcons.image(for: .home, appearance: effectiveAppearance)
            } else if let path = item.path, path.hasPrefix("/") {
                header.icon.image = NSWorkspace.shared.icon(forFile: path)
            } else {
                header.icon.image = nil
            }
            header.themedIcon.style = header.icon.image == nil ? item.themedIcon : nil
            header.isSelected = item === currentTab
            header.toolTip = item.path?.hasPrefix("/") == true ? item.path : item.header
        }
        let selected = currentTabIndex
        if stack.selectedIndex != selected {
            stack.selectedIndex = selected
            scrollsToSelection = true
            needsLayout = true
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        setContextTab(items.first { rows[ObjectIdentifier($0)]?.menu === menu })
    }

    func menuDidClose(_ menu: NSMenu) {
        Task { @MainActor [weak self] in self?.setContextTab(nil) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTabs()
        stack.needsDisplay = true
    }

    // LeftBottomBorderLine and RightBottomBorderLine on either side of the strip.
    override func draw(_ dirtyRect: NSRect) {
        NSColor.separatorColor.setFill()
        NSRect(x: 0, y: 0, width: scroll.frame.minX, height: 1).fill(using: .sourceOver)
        NSRect(x: scroll.frame.maxX, y: 0, width: bounds.maxX - scroll.frame.maxX, height: 1).fill(using: .sourceOver)
    }

    // macOS: WinUI's caption drag region -> NSWindow's native title-bar dragging.
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    // TabView_TabDragStarting
    private func beginDrag(_ item: TabBarItem, from header: Header, event: NSEvent) {
        guard let tab = item.contentFrame?.session.serialize(), let index = items.firstIndex(where: { $0 === item }),
              let image = stack.bitmapImageRepForCachingDisplay(in: header.frame) else { return }
        stack.cacheDisplay(in: header.frame, to: image)
        let contents = NSImage(size: header.frame.size)
        contents.addRepresentation(image)
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(tab, forType: Self.tabPasteboardType)
        let draggingItem = NSDraggingItem(pasteboardWriter: pasteboardItem)
        draggingItem.setDraggingFrame(header.bounds, contents: contents)
        dragged = (item, index, NSEvent.mouseLocation, .now)
        Self.tabDropHandled = false
        // A torn-off tab opens where it was dropped, so its image must not fly back to the strip first.
        header.beginDraggingSession(with: [draggingItem], event: event, source: self).animatesToStartingPositionsOnCancelOrFail = false
    }

    // macOS: only this app's tab bars accept a tab, so a drop on Finder or the desktop ends with no operation.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? .move : []
    }

    // TabView_TabDragCompleted and TabView_TabDroppedOutside
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        guard let dragged else { return }
        self.dragged = nil
        if Self.tabDropHandled {
            Self.tabDropHandled = false
            // Closing a window's last tab closes the window, so let the session release its source first.
            Task { @MainActor [weak self] in self?.closeTab(dragged.item) }
            return
        }
        // macOS: TabDragging_PreviewKeyDown -> an Escape-cancelled session ends with the button still held.
        let event = NSApp.currentEvent
        if NSEvent.pressedMouseButtons & 1 != 0 || (event?.type == .keyDown && event?.keyCode == 53) {
            moveTab(dragged.item, to: dragged.index)
            return
        }
        // TabDroppedOutside: no tab bar took the drop, wherever it landed, including this window's own content.
        let distance = hypot(screenPoint.x - dragged.start.x, screenPoint.y - dragged.start.y)
        guard operation == [],
              Self.tearsOff(tabCount: items.count, distance: distance, duration: Date.now.timeIntervalSince(dragged.time)),
              let tab = dragged.item.contentFrame?.session.serialize() else { return }
        // macOS: upstream removes the tab before the new instance starts; here the window opens first, so a failed
        // open leaves the tab where it was.
        let windowContext = Ioc.default.getRequiredService(IWindowContext.self)
        if windowContext.openTabInNewWindowHandler?(tab, screenPoint) == true { removeTab(dragged.item) }
    }

    private func dropIndex(for info: any NSDraggingInfo) -> Int {
        Self.dropIndex(at: stack.convert(info.draggingLocation, from: nil).x, tabMaxX: stack.arrangedSubviews.map(\.frame.maxX))
    }

    // TabView_TabStripDragOver; a tab from this strip reorders live, as TabView's CanReorderTabs does.
    // ponytail: TabStripDragAndDropUIOverrideCaption is not shown; the insertion marker shows the target. Add it as a
    // label in the drag image's components if the marker proves unclear.
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { draggingUpdated(sender) }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard let source = sender.draggingSource as? TabBar else { return [] }
        let index = dropIndex(for: sender)
        if source === self, let item = dragged?.item {
            moveTab(item, to: min(index, items.count - 1))
        } else {
            stack.dropIndex = index
        }
        return .move
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { stack.dropIndex = nil }
    override func draggingEnded(_ sender: any NSDraggingInfo) { stack.dropIndex = nil }

    // TabView_TabStripDrop
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        guard let source = sender.draggingSource as? TabBar else { return false }
        guard source !== self else { return true }
        guard let value = sender.draggingPasteboard.string(forType: Self.tabPasteboardType),
              let tab = TabBarItemParameter.deserialize(value) else { return false }
        addTab(tab, select: true, at: dropIndex(for: sender))
        Self.tabDropHandled = true
        return true
    }

    private func tabActionsMenu() -> NSMenu {
        App.commandMenu([
            .newWindow, .enterCompactOverlay, .exitCompactOverlay, .none, .splitPaneVertically, .splitPaneHorizontally,
            .arrangePanesVertically, .arrangePanesHorizontally, .closeActivePane
        ])
    }
}
