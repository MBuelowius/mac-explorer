// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine
import FilesAppControls

@MainActor
final class SettingsPage: NSView {
    // macOS: NavigateToPage's page-type switch -> a registry the navigation and the search index share.
    // A page that is not registered yet shows an empty placeholder.
    static let pages: [SettingsPageKind: () -> NSView] = [
        .generalPage: { GeneralPage() },
        .appearancePage: { AppearancePage() },
        .layoutPage: { LayoutPage() },
        .foldersPage: { FoldersPage() },
        .devToolsPage: { DevToolsPage() },
        .advancedPage: { AdvancedPage() },
        .aboutPage: { AboutPage() },
        .actionsPage: { ActionsPage() },
        .tagsPage: { TagsPage() },
    ]

    let viewModel = SettingsPageViewModel()
    private weak var appInstance: BaseShellPage?
    private let settingsSidebar: SidebarView
    private let pageHeaderTextBlock = NSTextField(labelWithString: "Settings".getLocalizedResource())
    private let settingsContentScrollViewer = NSScrollView()
    private let settingsContentFrame = NSView()
    private let searchPanel = NSStackView()
    private let searchHeading = NSTextField(labelWithString: "")
    private let noSearchResults = NSTextField(labelWithString: "NoSearchResults".getLocalizedResource())
    private let searchResultsList = NSStackView()
    private var subscription: AnyCancellable?

    init(_ arguments: BaseShellPage.NavigationArguments) {
        appInstance = arguments.associatedTabInstance
        settingsSidebar = SidebarView(innerContent: settingsContentScrollViewer, openPaneLength: 240,
                                      accessibilityLabel: "Settings".getLocalizedResource())
        super.init(frame: .zero)

        settingsSidebar.canResizePane = false
        pageHeaderTextBlock.font = .systemFont(ofSize: 20, weight: .semibold)
        let header = NSView()
        header.fill(with: pageHeaderTextBlock, insets: .init(top: 12, left: 16, bottom: 4, right: 0))
        settingsSidebar.header = header
        settingsSidebar.menuItemsSource = viewModel.navigationItems
        settingsSidebar.itemInvoked = { [weak self] args in
            guard let self, let item = args.item as? SettingsNavigationItem else { return }
            viewModel.clearSearch()
            guard viewModel.selectedPage != item.pageKind else { return }
            viewModel.setSelectedPage(item.pageKind)
            settingsContentScrollViewer.documentView?.scroll(.zero)
            navigateToPage(item.pageKind)
        }
        fill(with: settingsSidebar)

        searchHeading.font = .systemFont(ofSize: 20, weight: .semibold)
        searchHeading.lineBreakMode = .byTruncatingTail
        noSearchResults.textColor = App.brush("TextFillColorSecondaryBrush")
        searchResultsList.orientation = .vertical
        searchResultsList.alignment = .leading
        searchResultsList.spacing = 4
        searchPanel.orientation = .vertical
        searchPanel.alignment = .leading
        searchPanel.spacing = 4
        searchPanel.addArrangedSubview(searchHeading)
        searchPanel.setCustomSpacing(16, after: searchHeading)
        searchPanel.addArrangedSubview(noSearchResults)
        searchPanel.addArrangedSubview(searchResultsList)
        searchResultsList.widthAnchor.constraint(equalTo: searchPanel.widthAnchor).isActive = true

        settingsContentScrollViewer.drawsBackground = false
        settingsContentScrollViewer.hasVerticalScroller = true
        settingsContentScrollViewer.autohidesScrollers = true
        let document = DocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        settingsContentScrollViewer.documentView = document
        let grid = NSStackView(views: [settingsContentFrame, searchPanel])
        grid.orientation = .vertical
        grid.spacing = 0
        for view in grid.arrangedSubviews { view.widthAnchor.constraint(equalTo: grid.widthAnchor).isActive = true }
        document.fill(with: grid, insets: .init(top: 12, left: 24, bottom: 24, right: 24))
        document.widthAnchor.constraint(equalTo: settingsContentScrollViewer.contentView.widthAnchor).isActive = true

        subscription = viewModel.propertyChanged.sink { [weak self] _ in self?.updateSearchPanel() }
        let pageKind = arguments.selectItem.flatMap(SettingsPageKind.init(rawValue:)) ?? .generalPage
        navigateTo(.init(pageKind: pageKind))
        updateSearchPanel()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func applySearchQuery(_ query: String?) {
        if query?.trimmingCharacters(in: .whitespaces).isEmpty ?? true { viewModel.clearSearch() }
        else { viewModel.updateSearchResults(query) }
    }

    func navigateTo(_ navParams: SettingsNavigationParams) {
        guard let item = viewModel.navigationItems.first(where: { $0.pageKind == navParams.pageKind }) else { return }
        settingsSidebar.selectedItem = item
        viewModel.setSelectedPage(navParams.pageKind)
        navigateToPage(navParams.pageKind)
    }

    private func navigateToPage(_ selectedPage: SettingsPageKind) {
        settingsContentFrame.subviews.forEach { $0.removeFromSuperview() }
        settingsContentFrame.fill(with: Self.pages[selectedPage]?() ?? NSView())
    }

    func jumpToSearchResult(_ result: SettingsSearchResult) {
        viewModel.clearSearch()
        if viewModel.selectedPage != result.pageKind { navigateTo(.init(pageKind: result.pageKind)) }
        guard let page = settingsContentFrame.subviews.first else { return }
        // Expand the parent group so the nested card has a frame before scrolling to it.
        if let parent = result.parentHeaderText, let expander = Self.findExpander(page, parent), !expander.isExpanded {
            expander.isExpanded = true
        }
        layoutSubtreeIfNeeded()
        guard let target = Self.findTarget(page, result) else { return }
        target.scrollToVisible(target.bounds)
    }

    private func updateSearchPanel() {
        settingsContentFrame.isHidden = viewModel.isSearchActive
        searchPanel.isHidden = !viewModel.isSearchActive
        searchHeading.stringValue = viewModel.searchHeading
        noSearchResults.isHidden = !viewModel.hasNoSearchResults
        searchResultsList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for result in viewModel.searchResults {
            let card = SettingsCard(header: result.headerText, description: result.displayPath)
            card.onClick = { [weak self] in self?.jumpToSearchResult(result) }
            searchResultsList.addArrangedSubview(card)
            card.widthAnchor.constraint(equalTo: searchResultsList.widthAnchor).isActive = true
        }
    }

    override func layout() {
        super.layout()
        let expanded = bounds.width >= 600
        settingsSidebar.displayMode = expanded ? .expanded : .compact
        pageHeaderTextBlock.isHidden = !expanded
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let commands = Ioc.default.getRequiredService(ICommandManager.self)
        let menu = NSMenu()
        if commands.splitPaneHorizontally.isExecutable {
            let item = NSMenuItem(title: "SplitPane".getLocalizedResource(), action: nil, keyEquivalent: "")
            item.submenu = App.commandMenu([.splitPaneVertically, .splitPaneHorizontally])
            menu.addItem(item)
        }
        if commands.closeActivePane.isExecutable {
            let source = App.commandMenu([.closeActivePane])
            let item = source.items[0]
            source.removeItem(item)
            menu.addItem(item)
        }
        return menu.items.isEmpty ? nil : menu
    }

    private static func findExpander(_ root: NSView, _ header: String) -> SettingsExpander? {
        if let expander = root as? SettingsExpander, expander.header == header { return expander }
        return root.subviews.lazy.compactMap { findExpander($0, header) }.first
    }

    private static func findCard(_ root: NSView, _ header: String) -> SettingsCard? {
        if root is SettingsExpander { return nil }
        if let card = root as? SettingsCard, card.header == header { return card }
        return root.subviews.lazy.compactMap { findCard($0, header) }.first
    }

    private static func findTarget(_ root: NSView, _ result: SettingsSearchResult) -> NSView? {
        if let parent = result.parentHeaderText {
            return findExpander(root, parent)?.items.first { $0.header == result.headerText }
        }
        return findCard(root, result.headerText) ?? findExpander(root, result.headerText)
    }

    // Flipped so a short page starts at the top of the scroll view.
    private final class DocumentView: NSView {
        override var isFlipped: Bool { true }
    }
}
