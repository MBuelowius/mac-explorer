// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls
import FilesStorage

@MainActor
final class NavigationToolbar: NSView, NSMenuDelegate {
    private let viewModel = NavigationToolbarViewModel()
    private let commands = Ioc.default.getRequiredService(ICommandManager.self)
    private let appearanceSettings = Ioc.default.getRequiredService(IAppearanceSettingsService.self)
    private let resources = Ioc.default.getRequiredService(IResourcesService.self)
    private let omnibar = Omnibar(accessibilityLabel: "Path".getLocalizedResource(), clearButtonToolTip: "Clear".getLocalizedResource())
    private let breadcrumbBar = BreadcrumbBar(accessibilityLabel: "Path".getLocalizedResource())
    private let pathMode = OmnibarMode(modeName: "Path", placeholderText: "OmnibarPathModeTextPlaceholder".getLocalizedResource(), isDefault: true, iconOnActive: "Omnibar.Path", iconOnInactive: "Omnibar.Path")
    private let commandMode = OmnibarMode(modeName: "Commands", placeholderText: "OmnibarCommandPaletteModeTextPlaceholder".getLocalizedResource(), iconOnActive: "Omnibar.Commands", iconOnInactive: "Omnibar.Commands")
    private let searchMode = OmnibarMode(modeName: "Search", placeholderText: "OmnibarSearchModeTextPlaceholder".getLocalizedResource(), iconOnActive: "Omnibar.Search", iconOnInactive: "Omnibar.Search")
    private let sidebarButton = ToolbarButton(label: "ToggleSidebar".getLocalizedResource(), themedIcon: "PanelLeft")
    private let back = ToolbarButton(label: "", themedIcon: "NavBack")
    private let forward = ToolbarButton(label: "", themedIcon: "NavForward")
    private let up = ToolbarButton(label: "", themedIcon: "NavUp")
    private let refresh = ToolbarButton(label: "", themedIcon: "Refresh")
    private let shelf = ToolbarButton(label: "", themedIcon: "Shelf")
    private let statusCenter = ShowStatusCenterButton(viewModel: Ioc.default.getRequiredService(StatusCenterViewModel.self))
    private let more = ToolbarFlyoutButton(label: "MoreOptions".getLocalizedResource(), themedIcon: "More")
    private let labels = NSStackView()
    private var changes: Set<AnyCancellable> = []
    private var paneChanges: AnyCancellable?
    private var suggestions: Task<Void, Never>?
    private var omnibarAlignment: NSLayoutConstraint!
    var onToggleSidebar: (() -> Void)?

    init() {
        super.init(frame: .zero)
        let content = NSView()
        fill(with: content)

        let history = NSStackView(views: [back, forward, up, refresh, more])
        history.spacing = 0
        let navigationGlass = NSGlassEffectView()
        navigationGlass.cornerRadius = 18
        if #available(macOS 27.0, *) {
            navigationGlass.effectIsInteractive = true
        }
        navigationGlass.contentView = history
        history.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            history.leadingAnchor.constraint(equalTo: navigationGlass.leadingAnchor, constant: 2),
            history.trailingAnchor.constraint(equalTo: navigationGlass.trailingAnchor, constant: -2),
            history.topAnchor.constraint(equalTo: navigationGlass.topAnchor),
            history.bottomAnchor.constraint(equalTo: navigationGlass.bottomAnchor)
        ])
        let left = NSStackView(views: [sidebarButton, navigationGlass])
        left.spacing = 6
        labels.addArrangedSubview(shelf)
        labels.addArrangedSubview(statusCenter.button)
        labels.spacing = 4
        for button in [sidebarButton, back, more, forward, up, refresh, shelf, statusCenter.button] {
            button.showsLabel = false
            // AddressToolbarButtonStyle 36x32 with 14 pt glyphs. macOS: 36x36 with 15 pt SF Symbols, Finder's toolbar
            // button metrics on macOS 26.
            button.iconSize = 15
            button.cornerRadius = 18
            button.widthAnchor.constraint(equalToConstant: 36).isActive = true
            button.heightAnchor.constraint(equalToConstant: 36).isActive = true
        }
        for view in [left, omnibar, labels] {
            content.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        // macOS: the owner's window layout lines the address bar up with the content column right of the
        // sidebar; upstream starts it after the navigation buttons, which stays the floor when the sidebar is narrow.
        omnibarAlignment = omnibar.leadingAnchor.constraint(equalTo: content.leadingAnchor)
        omnibarAlignment.priority = .defaultHigh
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 48),
            left.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 6),
            left.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            omnibar.leadingAnchor.constraint(greaterThanOrEqualTo: left.trailingAnchor, constant: 4),
            omnibarAlignment,
            omnibar.trailingAnchor.constraint(equalTo: labels.leadingAnchor, constant: -4),
            omnibar.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            omnibar.heightAnchor.constraint(equalToConstant: omnibar.intrinsicContentSize.height),
            labels.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -4),
            labels.centerYAnchor.constraint(equalTo: content.centerYAnchor)
        ])

        for (button, code) in commandButtons {
            button.click = { [weak self] in
                guard let self else { return }
                App.execute(self.commands[code], in: self.window)
            }
        }
        sidebarButton.click = { [weak self] in self?.onToggleSidebar?() }
        more.flyout = { App.commandMenu([.navigateForward, .navigateUp, .refreshItems]) }
        for button in [back, forward] {
            button.menu = NSMenu()
            button.menu?.delegate = self
        }

        pathMode.contentOnInactive = breadcrumbBar
        pathMode.updateTextOnSelect = false
        commandMode.updateTextOnSelect = false
        commandMode.updateTextOnArrowKeys = false
        commandMode.isFirstSuggestionAutoSelected = true
        searchMode.updateTextOnSelect = false
        omnibar.modes = [pathMode, commandMode, searchMode]
        breadcrumbBar.emptySpaceClicked = { [weak self] in self?.editPath(initialText: nil) }
        breadcrumbBar.itemClicked = { [weak self] args in
            guard let path = args.item.representedObject as? String else { return }
            if args.pointerEvent?.modifierFlags.contains(.command) == true {
                Task { _ = await Ioc.default.getRequiredService(IMultitaskingContext.self).control?.addNewTab(path, select: true) }
            } else {
                self?.viewModel.shellPage?.navigateToPath(path)
            }
        }
        breadcrumbBar.itemDropDownFlyoutOpening = { [weak self] args in
            guard let self, let path = args.item?.representedObject as? String, path.hasPrefix("/") else { return }
            self.populate(args.flyout, withChildFoldersOf: path)
        }
        omnibar.textChanged = { [weak self] args in
            if args.reason == .userInput { self?.updateSuggestions(for: args.mode) }
        }
        omnibar.modeChanged = { [weak self] args in self?.updateSuggestions(for: args.newMode) }
        omnibar.querySubmitted = { [weak self] args in self?.submit(args) }
        omnibar.focusRedirectRequested = { [weak self] in self?.viewModel.shellPage?.owner?.focusActivePane() }
        commands.propertyChanged.sink { [weak self] in self?.updateButtons() }.store(in: &changes)
        appearanceSettings.propertyChanged.sink { [weak self] _ in self?.updateButtons() }.store(in: &changes)
        resources.resourcesChanged.sink { [weak self] in self?.needsDisplay = true }.store(in: &changes)
        updatePath()
        updateButtons()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // A flat fill, not glass, so this row and the selected tab above it render as one surface in every window state.
    // macOS: LayerOnMicaBaseAltFillColorDefault over Mica -> the window background, which the command bar and the
    // file area's surroundings below share.
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        // An address bar colour from the settings file tints the row, as App.Theme.AddressBar.BackgroundBrush does.
        if let color = resources.customColor(for: "App.Theme.AddressBar.BackgroundBrush") {
            color.setFill()
            bounds.fill(using: .sourceOver)
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func layout() {
        let isCompact = bounds.width < 641
        more.isHidden = !isCompact
        for button in [forward, up, refresh] { button.isHidden = isCompact }
        super.layout()
    }

    private var commandButtons: [(ToolbarButton, CommandCodes)] {
        [(back, .navigateBack), (forward, .navigateForward), (up, .navigateUp), (refresh, .refreshItems), (shelf, .toggleShelfPane)]
    }

    func bind(_ pane: BaseShellPage?) {
        guard viewModel.shellPage !== pane else { return }
        viewModel.shellPage = pane
        paneChanges = pane?.contentChanged.sink { [weak self] in self?.updatePath() }
        updatePath()
        updateButtons()
    }

    func alignAddressBar(to x: CGFloat) {
        if omnibarAlignment.constant != x { omnibarAlignment.constant = x }
    }

    func setSidebarToggleVisible(_ visible: Bool, isSidebarOpen: Bool) {
        sidebarButton.isHidden = !visible
        sidebarButton.state = isSidebarOpen ? .on : .off
    }

    private func updateButtons() {
        for (button, code) in commandButtons {
            let command = commands[code]
            button.label = command.label
            button.toolTip = command.labelWithHotKey
            button.setAccessibilityHelp(command.description)
            button.isEnabled = command.isExecutable
            button.state = command.isOn ? .on : .off
        }
        pathMode.modeName = commands.editPath.labelWithHotKey
        commandMode.modeName = commands.openCommandPalette.labelWithHotKey
        searchMode.modeName = commands.search.labelWithHotKey
        shelf.isHidden = !appearanceSettings.showShelfPaneToggleButton
    }

    private func updatePath() {
        suggestions?.cancel()
        let items = viewModel.breadcrumbs
        breadcrumbBar.itemsSource = items.map { item in
            let row = BreadcrumbBarItem(title: item.title ?? "")
            row.representedObject = item.path
            row.isChevronVisible = item.isChevronVisible
            row.itemToolTip = item.path
            return row
        }
        pathMode.text = viewModel.pathControlDisplayText == "Home" ? "Home".getLocalizedResource() : viewModel.pathControlDisplayText
        pathMode.itemsSource = []
        searchMode.placeholderText = (viewModel.shellPage?.pageType == .settings ? "SearchSettings" : "OmnibarSearchModeTextPlaceholder")
            .getLocalizedResource()
        if !omnibar.isFocused { omnibar.currentSelectedMode = pathMode }
    }

    func showStatusCenter() { statusCenter.showFlyout(fallbackAnchor: self) }

    func editPath(initialText: String?) {
        omnibar.currentSelectedMode = pathMode
        let location = viewModel.pathControlDisplayText
        pathMode.text = initialText ?? (location == "Home" ? "Home".getLocalizedResource() : location)
        if initialText == nil { omnibar.focusTextBox() } else { omnibar.focusWithCaretAtEnd() }
        updateSuggestions(for: pathMode)
    }

    func focusSearch() {
        omnibar.currentSelectedMode = searchMode
        omnibar.focusTextBox()
    }

    func openCommandPalette() {
        omnibar.currentSelectedMode = commandMode
        commandMode.text = ""
        omnibar.focusTextBox()
        updateSuggestions(for: commandMode)
    }

    private func updateSuggestions(for mode: OmnibarMode) {
        suggestions?.cancel()
        if mode === commandMode { mode.itemsSource = viewModel.commandSuggestions(for: mode.text) }
        if mode === pathMode {
            let query = mode.text
            suggestions = Task { [weak self, weak mode] in
                guard let self else { return }
                let items = await self.viewModel.pathSuggestions(for: query)
                guard !Task.isCancelled, let mode, mode.text == query else { return }
                mode.itemsSource = items
            }
        }
    }

    private func submit(_ args: OmnibarQuerySubmittedEventArgs) {
        if args.mode === pathMode {
            let input = args.item as? String ?? args.text
            if FTPAddress.matches(input.trimmingCharacters(in: .whitespacesAndNewlines)) {
                pathMode.text = viewModel.pathControlDisplayText
            }
            Task { [weak self] in await self?.viewModel.submitPath(input) }
        } else if args.mode === commandMode {
            let match = (args.item as? NavigationToolbarViewModel.OmnibarCommandPaletteModeSuggestionModel)
                ?? viewModel.commandSuggestions(for: args.text).first
            if let match { App.execute(match.command, in: window) }
        } else if let shellPage = viewModel.shellPage, shellPage.pageType == .settings {
            // Settings search: apply the query in-page, then hand focus back to the pane.
            (shellPage.itemDisplayFrame.subviews.first as? SettingsPage)?.applySearchQuery(args.text)
            searchMode.text = ""
            window?.makeFirstResponder(shellPage)
        } else {
            viewModel.shellPage?.submitSearch(args.text)
        }
    }

    // macOS: breadcrumb and history flyouts -> native menus populated from the active pane.
    private func populate(_ menu: NSMenu, withChildFoldersOf path: String) {
        menu.removeAllItems()
        for path in viewModel.children(of: path) {
            addNavigationItem(to: menu, title: FileManager.default.displayName(atPath: path), path: path)
        }
    }

    private func addNavigationItem(to menu: NSMenu, title: String, path: String) {
        let item = menu.addItem(withTitle: title, action: #selector(navigateMenuItem(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = path
    }

    @objc private func navigateMenuItem(_ item: NSMenuItem) {
        if let path = item.representedObject as? String { viewModel.shellPage?.navigateToPath(path) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let page = viewModel.shellPage else { return }
        let isBack = menu === back.menu
        let history = page.shellViewModel.history
        let stack = isBack ? history.backStack : history.forwardStack
        for (index, location) in stack.reversed().enumerated() {
            let title = NavigationToolbarViewModel.pathBoxItems(for: location.path).last?.title ?? location.path
            let item = menu.addItem(withTitle: title, action: #selector(navigateHistory(_:)), keyEquivalent: "")
            item.target = self
            item.tag = (index + 1) * (isBack ? -1 : 1)
        }
    }

    @objc private func navigateHistory(_ item: NSMenuItem) {
        guard let page = viewModel.shellPage else { return }
        for _ in 0..<abs(item.tag) {
            if item.tag < 0 { page.backClick() } else { page.forwardClick() }
        }
    }
}
