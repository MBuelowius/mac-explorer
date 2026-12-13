// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls

@MainActor
final class TabBar: BaseTabBar, NSMenuDelegate {
    private final class Header: NSStackView {
        var isSelected = false { didSet { needsDisplay = true } }

        override func draw(_ dirtyRect: NSRect) {
            App.brush(isSelected ? "TabViewItemHeaderBackgroundSelected" : "TabViewItemHeaderBackground").setFill()
            // OverlayCornerRadius through TopCornerRadiusFilterConverter: 8 on the top corners, square at the bottom.
            let shape = NSBezierPath(roundedRect: bounds, xRadius: 8, yRadius: 8)
            let bottom = isFlipped ? bounds.maxY - min(8, bounds.height) : bounds.minY
            shape.append(NSBezierPath(rect: NSRect(x: bounds.minX, y: bottom, width: bounds.width, height: min(8, bounds.height))))
            shape.fill()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            needsDisplay = true
        }
    }

    private let glass = NSGlassEffectView()
    private let content = NSView()
    private let scroll = NSScrollView()
    private let stack = NSStackView()
    private let addButton = ToolbarButton(label: "NewTab".getLocalizedResource(), themedIcon: nil)
    private let actionsButton = ToolbarFlyoutButton(label: "TabActions".getLocalizedResource(), themedIcon: "App.ThemedIcons.Panes.Single")
    private let appearanceSettings = Ioc.default.getRequiredService(IAppearanceSettingsService.self)
    private var rows: [ObjectIdentifier: (header: Header, select: ToolbarButton)] = [:]
    private var actionsWidth: NSLayoutConstraint?
    private var changes: Set<AnyCancellable> = []

    init() {
        super.init(frame: .zero)
        // macOS: WinUI TabView header and flyouts -> a title-bar Liquid Glass row, native focus rings and NSMenu.
        glass.cornerRadius = 0
        glass.tintColor = App.brush("WindowCaptionBackground")
        glass.contentView = content
        fill(with: glass)

        actionsButton.showsLabel = false
        addButton.showsLabel = false
        // macOS: WinUI's Segoe plus and close glyphs -> their AppKit symbol equivalents.
        addButton.iconImage = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        addButton.iconSize = 12
        addButton.click = { [weak self] in
            guard let self else { return }
            App.execute(commands.newTab, in: window)
        }
        actionsButton.flyout = { [weak self] in self?.tabActionsMenu() }

        scroll.drawsBackground = false
        scroll.hasHorizontalScroller = false
        scroll.hasVerticalScroller = false
        scroll.documentView = stack
        stack.orientation = .horizontal
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [actionsButton, scroll, addButton] {
            content.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }

        // macOS: the caption and leading icon column -> a leading inset for the AppKit traffic lights.
        NSLayoutConstraint.activate([
            actionsButton.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 78),
            scroll.leadingAnchor.constraint(equalTo: actionsButton.trailingAnchor, constant: 4),
            // macOS: TabView's 10 pt top margin dropped so the tab row centres on the traffic lights.
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.heightAnchor.constraint(equalToConstant: 30),
            addButton.leadingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: 2),
            addButton.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -4),
            addButton.widthAnchor.constraint(equalToConstant: 30),
            stack.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.heightAnchor)
        ])
        for button in [addButton, actionsButton] {
            button.heightAnchor.constraint(equalToConstant: 30).isActive = true
            button.centerYAnchor.constraint(equalTo: scroll.centerYAnchor).isActive = true
        }
        let actionsWidth = actionsButton.widthAnchor.constraint(equalToConstant: 40)
        actionsWidth.isActive = true
        self.actionsWidth = actionsWidth
        let width = scroll.widthAnchor.constraint(equalTo: stack.widthAnchor)
        width.priority = .defaultHigh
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

    private func reloadTabs() {
        stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        rows.removeAll(keepingCapacity: true)
        for item in items {
            let select = ToolbarButton()
            let close = ToolbarButton(label: "CloseTab".getLocalizedResource())
            close.iconImage = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
            close.showsLabel = false
            close.iconSize = 12
            select.click = { [weak self, weak item] in
                guard let self, let index = self.items.firstIndex(where: { $0 === item }) else { return }
                Task { await self.selectTab(at: index) }
            }
            close.click = { [weak self, weak item] in if let item { self?.closeTab(item) } }
            let row = Header(views: [select, close])
            row.spacing = 0
            row.widthAnchor.constraint(equalToConstant: 164).isActive = true
            close.widthAnchor.constraint(equalToConstant: 28).isActive = true
            select.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            let menu = App.commandMenu([
                .newTab, .duplicateSelectedTab, .closeTabsToTheLeftSelected, .closeTabsToTheRightSelected,
                .closeOtherTabsSelected, .reopenClosedTab
            ], prepare: { [weak self, weak item] in
                self?.setContextTab(item)
                return { [weak self] in self?.setContextTab(nil) }
            })
            menu.delegate = self
            select.menu = menu
            close.menu = menu
            row.menu = menu
            stack.addArrangedSubview(row)
            rows[ObjectIdentifier(item)] = (row, select)
        }
        updateTabs()
    }

    private func updateTabs() {
        actionsButton.isHidden = !appearanceSettings.showTabActions
        actionsWidth?.constant = appearanceSettings.showTabActions ? 40 : 0
        for item in items {
            guard let row = rows[ObjectIdentifier(item)] else { continue }
            row.select.label = item.header ?? ""
            row.select.themedIcon = item.themedIcon
            if item.path == "Home" {
                row.select.iconImage = SidebarSectionIcons.image(for: .home, appearance: effectiveAppearance)
            } else if let path = item.path, path.hasPrefix("/") {
                row.select.iconImage = NSWorkspace.shared.icon(forFile: path)
            } else {
                row.select.iconImage = nil
            }
            row.header.isSelected = item === currentTab
            row.select.setAccessibilityValue(item === currentTab)
            row.select.toolTip = item.path?.hasPrefix("/") == true ? item.path : item.header
            if item === currentTab { row.select.enclosingScrollView?.documentView?.scrollToVisible(row.select.convert(row.select.bounds, to: stack)) }
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        setContextTab(items.first { rows[ObjectIdentifier($0)]?.select.menu === menu })
    }

    func menuDidClose(_ menu: NSMenu) {
        Task { @MainActor [weak self] in self?.setContextTab(nil) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTabs()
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
