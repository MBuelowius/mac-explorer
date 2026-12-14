// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls

@MainActor
final class TabBar: BaseTabBar, NSMenuDelegate {
    // TabView_themeresources.xaml: TabViewItemMinWidth, TabViewItemMaxWidth, OverlayCornerRadius.
    nonisolated static let tabMinWidth: CGFloat = 100
    nonisolated static let tabMaxWidth: CGFloat = 240
    private static let cornerRadius: CGFloat = 8
    // TabViewItem.UpdateTabGeometry: the selected tab curves out by 4 at both bottom corners.
    private static let flare: CGFloat = 4
    // macOS: UpdateTitleBarInsets reserves the caption inset + 40 (138 without one); with no caption
    // buttons on the right, 40 still leaves room to grab the window.
    private static let dragAreaWidth: CGFloat = 40
    private static let addButtonWidth: CGFloat = 30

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

    // Draws TabViewItem's selected path, hover fill, separators and bottom line behind the headers.
    private final class Strip: NSStackView {
        var selectedIndex: Int? { didSet { needsDisplay = true } }
        var hoveredIndex: Int? { didSet { needsDisplay = true } }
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
            App.brush("CardStrokeColorDefaultBrush").setFill()
            let gap = selected.map { ($0.minX - TabBar.flare, $0.maxX + TabBar.flare) } ?? (bounds.maxX, bounds.maxX)
            NSRect(x: 0, y: 0, width: gap.0, height: 1).fill(using: .sourceOver)
            NSRect(x: gap.1, y: 0, width: bounds.maxX - gap.1, height: 1).fill(using: .sourceOver)
            App.brush("DividerStrokeColorDefaultBrush").setFill()
            for index in tabs.indices where TabBar.showsSeparator(at: index, selected: selectedIndex, hovered: hoveredIndex) {
                // TabViewItemSeparatorMargin 0,8,0,8.
                NSRect(x: tabs[index].maxX - 1, y: tabs[index].minY + 8, width: 1, height: tabs[index].height - 16).fill(using: .sourceOver)
            }
            if let hoveredIndex, hoveredIndex != selectedIndex, tabs.indices.contains(hoveredIndex) {
                App.brush("TabViewItemHeaderBackgroundPointerOver").setFill()
                Self.tabShape(tabs[hoveredIndex], flare: 0).fill()
            }
            if let selected {
                App.brush("TabViewItemHeaderBackgroundSelected").setFill()
                Self.tabShape(selected, flare: TabBar.flare).fill()
            }
        }

        // TabViewItem.UpdateTabGeometry; with no flare it is the hover fill's top-rounded TabContainer.
        private static func tabShape(_ rect: NSRect, flare f: CGFloat) -> NSBezierPath {
            let r = TabBar.cornerRadius
            let left = rect.minX, right = rect.maxX, top = rect.maxY, bottom = rect.minY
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
        var select: (() -> Void)?
        var hover: ((Bool) -> Void)?
        var isSelected = false {
            didSet {
                // TabViewItemHeaderForegroundSelected and SemiBold on the selected tab.
                // macOS: TextFillColorPrimary -> labelColor, which follows the system contrast setting.
                title.font = .systemFont(ofSize: 12, weight: isSelected ? .semibold : .regular)
                title.textColor = isSelected ? .labelColor : App.brush("TextFillColorSecondaryBrush")
                setAccessibilityValue(isSelected)
            }
        }

        init() {
            super.init(frame: .zero)
            // macOS: WinUI's Segoe close glyph -> the AppKit xmark symbol.
            close.iconImage = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
            close.showsLabel = false
            close.iconSize = 12
            title.lineBreakMode = .byTruncatingTail
            title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            themedIcon.iconSize = 16
            for view in [icon, themedIcon, title, close] {
                addSubview(view)
                view.translatesAutoresizingMaskIntoConstraints = false
            }
            // TabViewItemHeaderPadding 8,3,4,3, icon 16 with margin 0,0,10,0, close button 32x24 with margin 4,0,0,0.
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
                close.widthAnchor.constraint(equalToConstant: 32),
                close.heightAnchor.constraint(equalToConstant: 24)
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
        // Selecting on mouse down keeps the click away from TabBar's window drag.
        override func mouseDown(with event: NSEvent) { select?() }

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

        // macOS: the caption and leading icon column -> a leading inset for the AppKit traffic lights.
        NSLayoutConstraint.activate([
            actionsButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 78),
            scroll.leadingAnchor.constraint(equalTo: actionsButton.trailingAnchor),
            // macOS: TabView's 10 pt top margin dropped so the tab row centres on the traffic lights.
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
        for button in [addButton, actionsButton] {
            button.heightAnchor.constraint(equalToConstant: 30).isActive = true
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
        updateTabs()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func layout() {
        let leading = 78 + (actionsWidth?.constant ?? 0)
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
        stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        rows.removeAll(keepingCapacity: true)
        stack.hoveredIndex = nil
        for item in items {
            let header = Header()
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
            let menu = App.commandMenu([
                .newTab, .duplicateSelectedTab, .closeTabsToTheLeftSelected, .closeTabsToTheRightSelected,
                .closeOtherTabsSelected, .reopenClosedTab
            ], prepare: { [weak self, weak item] in
                self?.setContextTab(item)
                return { [weak self] in self?.setContextTab(nil) }
            })
            menu.delegate = self
            header.menu = menu
            header.close.menu = menu
            stack.addArrangedSubview(header)
            rows[ObjectIdentifier(item)] = header
        }
        needsLayout = true
        updateTabs()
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
        App.brush("CardStrokeColorDefaultBrush").setFill()
        NSRect(x: 0, y: 0, width: scroll.frame.minX, height: 1).fill(using: .sourceOver)
        NSRect(x: scroll.frame.maxX, y: 0, width: bounds.maxX - scroll.frame.maxX, height: 1).fill(using: .sourceOver)
    }

    // macOS: WinUI's caption drag region -> NSWindow's native title-bar dragging.
    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    private func tabActionsMenu() -> NSMenu {
        App.commandMenu([
            .newWindow, .enterCompactOverlay, .exitCompactOverlay, .splitPaneVertically, .splitPaneHorizontally,
            .arrangePanesVertically, .arrangePanesHorizontally, .closeActivePane
        ])
    }
}
