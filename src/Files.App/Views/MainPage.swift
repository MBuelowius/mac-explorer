// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls

@MainActor
final class MainPage: NSView, NSMenuDelegate {
    private let viewModel: MainPageViewModel
    private let sidebarViewModel = SidebarViewModel()
    private let tabControl = TabBar()
    private let navToolbar = NavigationToolbar()
    private let toolbar = Toolbar()
    private let pageContent = NSView()
    private let backgroundImageView = AppBackgroundImageView()
    private var backgroundImageSource: String?
    var hasBackgroundImage: Bool { backgroundImageView.image != nil && backgroundImageView.opacity > 0 }
    private let sidebarControl: SidebarView
    private let innerContent = NSView()
    private let infoPaneSplitView = InfoPaneSplitView()
    private let infoPane = InfoPane()
    private var infoPaneMinimum: NSLayoutConstraint?
    private let infoPaneSettings = Ioc.default.getRequiredService(IInfoPaneSettingsService.self)
    private let appBackground = NSView()
    private var toolbarHeight: NSLayoutConstraint?
    private var toolbarSpacing: NSLayoutConstraint?
    private let shelfPane = ShelfPane(viewModel: Ioc.default.getRequiredService(ShelfViewModel.self),
                                      shelfContext: Ioc.default.getRequiredService(IShelfContext.self))
    private var contentTrailing: [NSLayoutConstraint] = []
    private let contentContext = Ioc.default.getRequiredService(IMultiPanesContext.self)
    private let sidebarContext = Ioc.default.getRequiredService(ISidebarContext.self)
    private let tabsContext = Ioc.default.getRequiredService(IMultitaskingContext.self)
    private let homeContext = Ioc.default.getRequiredService(IHomePageContext.self)
    private let shelfContext = Ioc.default.getRequiredService(IShelfContext.self)
    private let tagsContext = Ioc.default.getRequiredService(ITagsContext.self)
    private var changes: Set<AnyCancellable> = []
    private var paneChanges: AnyCancellable?
    private var pageChanges: Set<AnyCancellable> = []
    private weak var displayedTab: ShellPanesPage?
    private var isMinimalPaneOpen = false
    private weak var rightClickedSidebarItem: (any INavigationControlItem)?
    private var selectedTaggedItems: [(path: String, isFolder: Bool)] = []

    init(viewModel: MainPageViewModel, initialPath: String?, restoreSession: Bool, restoredState: MainPageViewModel.RestorableState?) {
        self.viewModel = viewModel
        sidebarControl = SidebarView(
            innerContent: innerContent, openPaneLength: viewModel.appearance.sidebarWidth,
            // macOS: App.Theme.Sidebar.BackgroundBrush tints the sidebar material only when the user set a colour.
            accessibilityLabel: "Sidebar".getLocalizedResource()
        )
        super.init(frame: .zero)
        // macOS: upstream floats this pane as an inset card; docked, it is a sidebar-material column flush with the
        // window's left and bottom edges, as AppKit sidebars are.
        sidebarControl.useFloatingPaneStyle = false

        // macOS: WinUI's Mica backdrop under the tab strip -> the titlebar material, dimmed with the window as AppKit
        // title bars are; the navigation row below and the selected tab are the opaque window background.
        let titlebarMaterial = NSVisualEffectView()
        titlebarMaterial.material = .titlebar
        titlebarMaterial.blendingMode = .behindWindow
        addSubview(titlebarMaterial)
        titlebarMaterial.translatesAutoresizingMaskIntoConstraints = false
        // macOS: App.Theme.BackgroundBrush under the translucent panes -> a tint over the title-bar material.
        appBackground.wantsLayer = true
        addSubview(appBackground)
        appBackground.translatesAutoresizingMaskIntoConstraints = false

        addSubview(backgroundImageView)
        backgroundImageView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            backgroundImageView.leadingAnchor.constraint(equalTo: leadingAnchor),
            backgroundImageView.trailingAnchor.constraint(equalTo: trailingAnchor),
            backgroundImageView.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        updateBackgroundImage()

        for view in [tabControl, navToolbar, sidebarControl] {
            addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            view.leadingAnchor.constraint(equalTo: leadingAnchor).isActive = true
            view.trailingAnchor.constraint(equalTo: trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            tabControl.topAnchor.constraint(equalTo: topAnchor),
            // The selected tab meets the address bar below it.
            tabControl.heightAnchor.constraint(equalToConstant: TabBar.height),
            navToolbar.topAnchor.constraint(equalTo: tabControl.bottomAnchor),
            sidebarControl.topAnchor.constraint(equalTo: navToolbar.bottomAnchor),
            titlebarMaterial.topAnchor.constraint(equalTo: topAnchor),
            titlebarMaterial.bottomAnchor.constraint(equalTo: tabControl.bottomAnchor),
            titlebarMaterial.leadingAnchor.constraint(equalTo: leadingAnchor),
            titlebarMaterial.trailingAnchor.constraint(equalTo: trailingAnchor),
            appBackground.topAnchor.constraint(equalTo: topAnchor),
            appBackground.bottomAnchor.constraint(equalTo: bottomAnchor),
            appBackground.leadingAnchor.constraint(equalTo: leadingAnchor),
            appBackground.trailingAnchor.constraint(equalTo: trailingAnchor),
            sidebarControl.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        for view in [toolbar, infoPaneSplitView] {
            innerContent.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            view.leadingAnchor.constraint(equalTo: innerContent.leadingAnchor).isActive = true
            contentTrailing.append(view.trailingAnchor.constraint(equalTo: innerContent.trailingAnchor))
        }
        // Upstream's ShelfPane column: the last column of the inner grid, spanning the toolbar and the page content, with
        // a 4 pt gap. An info pane belongs between the page content and this column.
        innerContent.addSubview(shelfPane)
        shelfPane.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate(contentTrailing + [
            shelfPane.topAnchor.constraint(equalTo: innerContent.topAnchor),
            shelfPane.bottomAnchor.constraint(equalTo: innerContent.bottomAnchor, constant: -8),
            shelfPane.trailingAnchor.constraint(equalTo: innerContent.trailingAnchor, constant: -8)
        ])
        shelfPane.itemFocused = { [weak self] in
            App.execute(Ioc.default.getRequiredService(ICommandManager.self)[.clearSelection], in: self?.window)
        }
        let toolbarHeight = toolbar.heightAnchor.constraint(equalToConstant: toolbar.intrinsicContentSize.height)
        let toolbarSpacing = infoPaneSplitView.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 4)
        self.toolbarHeight = toolbarHeight
        self.toolbarSpacing = toolbarSpacing
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: innerContent.topAnchor), toolbarHeight, toolbarSpacing,
            backgroundImageView.topAnchor.constraint(equalTo: infoPaneSplitView.topAnchor),
            infoPaneSplitView.bottomAnchor.constraint(equalTo: innerContent.bottomAnchor, constant: -8),
            pageContent.widthAnchor.constraint(greaterThanOrEqualToConstant: 208),
            pageContent.heightAnchor.constraint(greaterThanOrEqualToConstant: 100)
        ])

        // macOS: upstream's Grid columns with a GridSplitter -> a split view whose divider is the gap between the cards.
        infoPaneSplitView.addArrangedSubview(pageContent)
        infoPaneSplitView.setHoldingPriority(.defaultLow, forSubviewAt: 0)
        NotificationCenter.default.publisher(for: NSSplitView.didResizeSubviewsNotification, object: infoPaneSplitView)
            .sink { [weak self] _ in
                // Only a divider drag stores the size, as upstream saves it when the splitter manipulation completes.
                guard let self, infoPaneSplitView.isDraggingDivider, infoPane.superview != nil else { return }
                if infoPane.position == .right { infoPaneSettings.verticalSizePx = infoPane.frame.width } else { infoPaneSettings.horizontalSizePx = infoPane.frame.height }
            }
            .store(in: &changes)
        infoPaneSettings.propertyChanged.sink { [weak self] key in
            if key == "IsInfoPaneEnabled" { self?.loadPaneChanged() }
        }.store(in: &changes)

        tabControl.propertyChanged.sink { [weak self] key in
            if key == "currentTabIndex" || key == "items" { self?.displayCurrentTab() }
        }.store(in: &changes)
        sidebarViewModel.changed.sink { [weak self] in self?.reloadSidebar() }.store(in: &changes)
        let resources = Ioc.default.getRequiredService(IResourcesService.self)
        resources.resourcesChanged.sink { [weak self] in self?.applyThemeColors(resources) }.store(in: &changes)
        applyThemeColors(resources)
        viewModel.appearance.propertyChanged.sink { [weak self] key in
            guard let self else { return }
            if key == "SidebarWidth" { sidebarControl.openPaneLength = viewModel.appearance.sidebarWidth }
            if ["AppThemeBackgroundImageSource", "AppThemeBackgroundImageFit", "AppThemeBackgroundImageOpacity",
                "AppThemeBackgroundImageVerticalAlignment", "AppThemeBackgroundImageHorizontalAlignment"].contains(key) {
                updateBackgroundImage()
            }
            updateSidebarDisplayMode()
            updateToolbarVisibility()
        }.store(in: &changes)
        tabControl.general.propertyChanged.sink { [weak self] key in
            if key == "ShowShelfPane" { self?.updateShelfPane() }
        }.store(in: &changes)
        sidebarControl.paneLengthChanged = { [weak self] in self?.viewModel.appearance.sidebarWidth = $0 }
        sidebarControl.displayModeChanged = { [weak self] mode in
            guard let self, mode != .minimal else { return }
            viewModel.appearance.isSidebarOpen = mode == .expanded
            updateSidebarDisplayMode()
        }
        NotificationCenter.default.publisher(for: NSView.frameDidChangeNotification, object: innerContent)
            .sink { [weak self] _ in
                guard let self else { return }
                navToolbar.alignAddressBar(to: innerContent.convert(NSPoint.zero, to: navToolbar).x)
                loadPaneChanged()
            }
            .store(in: &changes)
        sidebarControl.onLightDismiss = { [weak self] in self?.setMinimalSidebarOpen(false) }
        navToolbar.onToggleSidebar = { [weak self] in
            if let self { self.setMinimalSidebarOpen(!self.isMinimalPaneOpen) }
        }
        sidebarControl.itemInvoked = { [weak self] args in
            guard let self, let path = args.item.path else { return }
            if args.pointerEvent?.buttonNumber == 2 || args.pointerEvent?.modifierFlags.contains(.command) == true {
                Task { _ = await self.tabControl.addNewTab(path, select: self.tabControl.general.alwaysSwitchToNewlyOpenedTab) }
            } else {
                displayedTab?.activePaneOrColumn?.navigateToPath(path)
                displayedTab?.focusActivePane()
            }
            if sidebarControl.displayMode == .minimal { setMinimalSidebarOpen(false) }
        }
        sidebarControl.itemContextInvoked = { [weak self] args in self?.sidebarMenu(for: args.item) }
        sidebarControl.itemDragOver = { [weak self] args in
            self?.sidebarViewModel.canReorderPinnedItem(args) == true ? .move : []
        }
        sidebarControl.itemDropped = { [weak self] args in self?.sidebarViewModel.reorderPinnedItem(args) ?? false }

        reloadSidebar()
        updateToolbarVisibility()
        updateShelfPane()
        viewModel.loadTabs(in: tabControl, initialPath: initialPath, restoreSession: restoreSession, restoredState: restoredState)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // The app background shows through upstream's transparent sidebar, so the sidebar takes it when it has no colour.
    private func applyThemeColors(_ resources: any IResourcesService) {
        let background = resources.customColor(for: "App.Theme.BackgroundBrush")
        appBackground.layer?.backgroundColor = background?.cgColor
        sidebarControl.paneBackgroundBrush = resources.customColor(for: "App.Theme.Sidebar.BackgroundBrush") ?? background ?? .clear
    }

    override func layout() {
        super.layout()
        updateSidebarDisplayMode()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        reloadSidebar()
    }

    func selectNumberedTab(_ number: Int) -> Bool { tabControl.selectNumberedTab(number) }
    func saveSession() { viewModel.saveSession(tabControl) }
    func encodeSession(with coder: NSCoder) { viewModel.restorableState(of: tabControl)?.encode(with: coder) }
    private var ownsContexts: Bool { tabsContext.control === tabControl }

    func bindContexts() {
        tabsContext.control = tabControl
        contentContext.updatePage(displayedTab)
        sidebarContext.rightClickedItem = rightClickedSidebarItem
        sidebarContext.canToggleSidebar = sidebarControl.displayMode != .minimal
        homeContext.rightClickedItem = nil
        homeContext.itemContextFlyoutMenu = nil
        homeContext.selectedTaggedItems = []
        shelfContext.selectedItems = []
        tagsContext.taggedItems = selectedTaggedItems
    }

    func unbindContexts() {
        guard ownsContexts else { return }
        tabsContext.control = nil
        contentContext.updatePage(nil)
        sidebarContext.rightClickedItem = nil
        sidebarContext.canToggleSidebar = false
        homeContext.rightClickedItem = nil
        homeContext.itemContextFlyoutMenu = nil
        homeContext.selectedTaggedItems = []
        shelfContext.selectedItems = []
        tagsContext.taggedItems = []
    }

    private func displayCurrentTab() {
        let page = tabControl.currentTab?.contentFrame
        guard page !== displayedTab else { return }
        paneChanges = nil
        displayedTab?.navigationToolbar = nil
        pageContent.subviews.forEach { $0.removeFromSuperview() }
        displayedTab = page
        if let page {
            page.navigationToolbar = navToolbar
            pageContent.fill(with: page)
        }
        if ownsContexts { contentContext.updatePage(page) }
        paneChanges = page?.propertyChanged.sink { [weak self] key in
            if key == "activePaneOrColumn" { self?.updateActivePane() }
        }
        updateActivePane()
        if window?.isKeyWindow == true { page?.focusActivePane() }
    }

    private func updateActivePane() {
        let pane = displayedTab?.activePaneOrColumn as? BaseShellPage
        navToolbar.bind(pane)
        toolbar.bind(pane)
        infoPane.viewModel.bind(pane)
        pageChanges.removeAll()
        pane?.contentChanged.sink { [weak self] in
            self?.updateSidebarSelection()
            self?.updateToolbarVisibility()
            self?.loadPaneChanged()
        }.store(in: &pageChanges)
        pane?.propertyChanged.sink { [weak self] key in
            if key == "selectedItems" || key == "listedItems" { self?.updateTagsContext() }
        }.store(in: &pageChanges)
        updateSidebarSelection()
        updateToolbarVisibility()
        updateTagsContext()
        loadPaneChanged()
    }

    func showStatusCenter() { navToolbar.showStatusCenter() }

    func toggleMediaPlayback() -> Bool { infoPane.viewModel.toggleMediaPlayback() }

    private func updateBackgroundImage() {
        let source = viewModel.appearance.appThemeBackgroundImageSource
        if source != backgroundImageSource {
            backgroundImageSource = source
            backgroundImageView.image = source.isEmpty ? nil : NSImage(contentsOfFile: source)
        }
        backgroundImageView.fit = viewModel.appearance.appThemeBackgroundImageFit
        backgroundImageView.opacity = CGFloat(viewModel.appearance.appThemeBackgroundImageOpacity)
        backgroundImageView.verticalAlignment = viewModel.appearance.appThemeBackgroundImageVerticalAlignment
        backgroundImageView.horizontalAlignment = viewModel.appearance.appThemeBackgroundImageHorizontalAlignment
        backgroundImageView.needsDisplay = true
    }

    private func loadPaneChanged() {
        let page = displayedTab?.activePaneOrColumn?.pageType ?? ContentPageTypes.none
        let isMultiPane = displayedTab?.isMultiPaneActive == true
        let windowSize = window?.frame.size ?? .zero
        let isBigEnough = windowSize.width > 450 && windowSize.height > 450 || innerContent.bounds.width > 700 && windowSize.height > 360
        let shouldPreviewPaneBeDisplayed = (![ContentPageTypes.home, .releaseNotes, .settings, .none].contains(page) || isMultiPane) && isBigEnough
        infoPane.viewModel.shouldPreviewPaneBeActive = infoPaneSettings.isInfoPaneEnabled && shouldPreviewPaneBeDisplayed
        updatePositioning()
    }

    private func updatePositioning() {
        guard infoPane.viewModel.shouldPreviewPaneBeActive else {
            if infoPane.superview != nil { infoPaneSplitView.removeArrangedSubview(infoPane); infoPane.removeFromSuperview() }
            return
        }
        let previous = infoPane.superview == nil ? PreviewPanePositions.none : infoPane.position
        infoPane.updatePosition(innerContent.bounds.width)
        guard infoPane.position != previous else { return }
        let isRight = infoPane.position == .right
        infoPaneSplitView.isVertical = isRight
        if infoPane.superview == nil {
            infoPaneSplitView.addArrangedSubview(infoPane)
            infoPaneSplitView.setHoldingPriority(.init(260), forSubviewAt: 1)
        }
        infoPaneMinimum?.isActive = false
        infoPaneMinimum = isRight ? infoPane.widthAnchor.constraint(greaterThanOrEqualToConstant: 150)
            : infoPane.heightAnchor.constraint(greaterThanOrEqualToConstant: 140)
        infoPaneMinimum?.isActive = true
        infoPaneSplitView.layoutSubtreeIfNeeded()
        let length = isRight ? infoPaneSplitView.bounds.width : infoPaneSplitView.bounds.height
        let size = isRight ? infoPaneSettings.verticalSizePx : infoPaneSettings.horizontalSizePx
        infoPaneSplitView.setPosition(length - size - infoPaneSplitView.dividerThickness, ofDividerAt: 0)
    }

    private func updateTagsContext() {
        let pane = displayedTab?.activePaneOrColumn as? BaseShellPage
        let isTagPage = pane?.shellViewModel.location.path.hasPrefix("tag:") == true
        selectedTaggedItems = isTagPage ? (pane?.selectedItems ?? []).compactMap { item in
            item.itemPath.map { (path: $0, isFolder: item.isFolder) }
        } : []
        if ownsContexts { tagsContext.taggedItems = selectedTaggedItems }
    }

    private func reloadSidebar() {
        sidebarControl.menuItemsSource = sidebarViewModel.flatSidebarItems
        updateSidebarSelection()
    }

    private func updateSidebarSelection() {
        let path = (displayedTab?.activePaneOrColumn as? BaseShellPage)?.shellViewModel.location.path
        sidebarControl.selectedItem = sidebarViewModel.selection(for: path)
    }

    private func setMinimalSidebarOpen(_ open: Bool) {
        isMinimalPaneOpen = open
        updateSidebarDisplayMode()
    }

    private func updateSidebarDisplayMode() {
        let minimal = bounds.width < 641
        let next: SidebarDisplayMode = minimal ? .minimal : viewModel.appearance.isSidebarOpen ? .expanded : .compact
        if sidebarControl.displayMode != next {
            sidebarControl.displayMode = next
            if minimal { isMinimalPaneOpen = false }
        }
        let open = !minimal || isMinimalPaneOpen
        if sidebarControl.isPaneOpen != open { sidebarControl.isPaneOpen = open }
        if ownsContexts {
            let canToggle = next != .minimal
            if sidebarContext.canToggleSidebar != canToggle { sidebarContext.canToggleSidebar = canToggle }
        }
        navToolbar.setSidebarToggleVisible(minimal, isSidebarOpen: open)
    }

    private func updateShelfPane() {
        let visible = tabControl.general.showShelfPane
        shelfPane.isHidden = !visible
        for constraint in contentTrailing { constraint.constant = visible ? -(shelfPane.fittingSize.width + 12) : 0 }
    }

    private func updateToolbarVisibility() {
        let type = displayedTab?.activePaneOrColumn?.pageType
        let visible = viewModel.appearance.showToolbar && type != .settings && type != .releaseNotes
        toolbar.isHidden = !visible
        toolbarHeight?.constant = visible ? toolbar.intrinsicContentSize.height : 0
        toolbarSpacing?.constant = visible ? 4 : 0
    }

    // macOS: WinUI sidebar item context flyouts -> native menus validating the right-clicked location.
    private func sidebarMenu(for item: (any ISidebarItemModel)?) -> NSMenu? {
        let location = (item as? SidebarViewModel.SidebarItem)?.location
        rightClickedSidebarItem = location
        if ownsContexts { sidebarContext.rightClickedItem = location }
        guard let location, let path = location.path, path != "Home" else {
            if location != nil { return nil }
            let menu = NSMenu()
            let general = tabControl.general
            let sections: [(String, ReferenceWritableKeyPath<any IGeneralSettingsService, Bool>)] = [
                ("Pinned", \.showPinnedSection), ("Drives", \.showDrivesSection), ("SidebarCloudDrives", \.showCloudDrivesSection),
                ("Network", \.showNetworkSection), ("FileTags", \.showFileTagsSection)
            ]
            for (resource, setting) in sections {
                let item = menu.addItem(withTitle: resource.getLocalizedResource(), action: #selector(toggleSidebarSection(_:)), keyEquivalent: "")
                item.target = self
                item.state = general[keyPath: setting] ? .on : .off
                item.representedObject = setting
            }
            return menu
        }
        var codes: [CommandCodes] = [.openInNewTabFromSidebar, .openInNewWindowFromSidebar, .openInNewPaneFromSidebar, .openInOtherPaneFromSidebar]
        if location is RecycleBinLocationItem {
            codes += [.none, .emptyRecycleBin]
        } else if location.itemType != .fileTag {
            codes += [.none, .openTerminalFromSidebar, .copyItemFromSidebar]
            if location.section == .pinned { codes += [.none, .unpinFolderFromSidebar] }
        }
        let menu = App.commandMenu(codes, prepare: { [weak self, weak location] in
            self?.sidebarContext.rightClickedItem = location
            return { [weak self] in
                guard let self, self.ownsContexts else { return }
                self.sidebarContext.rightClickedItem = nil
            }
        })
        menu.delegate = self
        return menu
    }

    @objc private func toggleSidebarSection(_ item: NSMenuItem) {
        guard let setting = item.representedObject as? ReferenceWritableKeyPath<any IGeneralSettingsService, Bool> else { return }
        tabControl.general[keyPath: setting].toggle()
    }

    func menuDidClose(_ menu: NSMenu) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            self.rightClickedSidebarItem = nil
            if self.ownsContexts { self.sidebarContext.rightClickedItem = nil }
        }
    }
}

@MainActor
private final class AppBackgroundImageView: NSView {
    var image: NSImage?
    var fit: Stretch = .uniformToFill
    var opacity: CGFloat = 1
    var verticalAlignment: VerticalAlignment = .center
    var horizontalAlignment: HorizontalAlignment = .center

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, image.size.width > 0, image.size.height > 0, bounds.width > 0, bounds.height > 0 else { return }
        let scaleX = bounds.width / image.size.width
        let scaleY = bounds.height / image.size.height
        let scale: CGFloat
        switch fit {
        case .none: scale = 1
        case .fill: scale = 0
        case .uniform: scale = min(scaleX, scaleY)
        case .uniformToFill: scale = max(scaleX, scaleY)
        }
        let size = fit == .fill ? bounds.size : NSSize(width: image.size.width * scale, height: image.size.height * scale)
        let x: CGFloat
        switch horizontalAlignment {
        case .left: x = 0
        case .center, .stretch: x = (bounds.width - size.width) / 2
        case .right: x = bounds.width - size.width
        }
        let y: CGFloat
        switch verticalAlignment {
        case .top: y = 0
        case .center, .stretch: y = (bounds.height - size.height) / 2
        case .bottom: y = bounds.height - size.height
        }
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: bounds).addClip()
        image.draw(in: NSRect(origin: NSPoint(x: x, y: y), size: size), from: .zero, operation: .sourceOver,
                   fraction: max(0, min(opacity, 1)), respectFlipped: true, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
    }
}

// macOS: upstream's GridSplitter is transparent and sits in the 8 pt gap between the file area and the pane card.
private final class InfoPaneSplitView: NSSplitView {
    // Layout and window resizes move the divider too and post the same notification with a divider index.
    private(set) var isDraggingDivider = false

    override var dividerThickness: CGFloat { 8 }
    override func drawDivider(in rect: NSRect) {}

    // NSSplitView tracks the divider drag inside mouseDown and returns on mouse up.
    override func mouseDown(with event: NSEvent) {
        isDraggingDivider = true
        defer { isDraggingDivider = false }
        super.mouseDown(with: event)
    }
}
