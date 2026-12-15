// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine

@MainActor
final class SettingsPage: NSView, NSTableViewDataSource, NSTableViewDelegate {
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
    private let settingsSidebar = NSTableView()
    private let settingsContentScrollViewer = NSScrollView()
    private let settingsContentFrame = NSView()
    private let searchPanel = NSStackView()
    private let searchHeading = NSTextField(labelWithString: "")
    private let noSearchResults = NSTextField(labelWithString: "NoSearchResults".getLocalizedResource())
    private let searchResultsList = NSStackView()
    private var subscription: AnyCancellable?

    init(_ arguments: BaseShellPage.NavigationArguments) {
        appInstance = arguments.associatedTabInstance
        super.init(frame: .zero)

        // macOS: the NavigationView pane with its own "Settings" header -> a plain source list beside the page, as in
        // System Settings; the tab and the address bar already name the page. Arrow keys move between pages.
        settingsSidebar.style = .sourceList
        settingsSidebar.headerView = nil
        settingsSidebar.backgroundColor = .clear
        settingsSidebar.rowSizeStyle = .default
        settingsSidebar.addTableColumn(NSTableColumn(identifier: .init("Page")))
        settingsSidebar.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        settingsSidebar.setAccessibilityLabel("Settings".getLocalizedResource())
        settingsSidebar.dataSource = self
        settingsSidebar.delegate = self
        let sidebarScroll = NSScrollView()
        sidebarScroll.documentView = settingsSidebar
        sidebarScroll.drawsBackground = false
        sidebarScroll.hasVerticalScroller = true
        sidebarScroll.autohidesScrollers = true
        sidebarScroll.contentInsets = .init(top: 8, left: 0, bottom: 8, right: 0)
        // A straight hairline between the list and the page; a box taller than wide draws a vertical separator.
        let divider = NSBox(frame: NSRect(x: 0, y: 0, width: 1, height: 10))
        divider.boxType = .separator
        divider.setContentHuggingPriority(.init(1), for: .vertical)
        for view in [sidebarScroll, divider, settingsContentScrollViewer] {
            addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
            view.topAnchor.constraint(equalTo: topAnchor).isActive = true
            view.bottomAnchor.constraint(equalTo: bottomAnchor).isActive = true
        }
        // ponytail: a fixed 200 pt list instead of upstream's compact icon-only pane below 600 pt; the tab is rarely that narrow.
        NSLayoutConstraint.activate([
            sidebarScroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            sidebarScroll.widthAnchor.constraint(equalToConstant: 200),
            divider.leadingAnchor.constraint(equalTo: sidebarScroll.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: 1),
            settingsContentScrollViewer.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            settingsContentScrollViewer.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])

        searchHeading.font = .systemFont(ofSize: 15, weight: .semibold)
        searchHeading.lineBreakMode = .byTruncatingTail
        noSearchResults.textColor = .secondaryLabelColor
        searchResultsList.orientation = .vertical
        searchResultsList.alignment = .leading
        searchResultsList.spacing = 0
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
        // System Settings' content column: at most 680 pt wide, centred, with 20 pt margins.
        document.addSubview(grid)
        grid.translatesAutoresizingMaskIntoConstraints = false
        let fillWidth = grid.widthAnchor.constraint(equalTo: document.widthAnchor, constant: -40)
        fillWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: document.topAnchor, constant: 20),
            grid.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -20),
            grid.centerXAnchor.constraint(equalTo: document.centerXAnchor),
            grid.widthAnchor.constraint(lessThanOrEqualToConstant: 680),
            grid.widthAnchor.constraint(lessThanOrEqualTo: document.widthAnchor, constant: -40),
            fillWidth
        ])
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
        guard let row = viewModel.navigationItems.firstIndex(where: { $0.pageKind == navParams.pageKind }) else { return }
        viewModel.setSelectedPage(navParams.pageKind)
        settingsSidebar.selectRowIndexes([row], byExtendingSelection: false)
        navigateToPage(navParams.pageKind)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { viewModel.navigationItems.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let item = viewModel.navigationItems[row]
        let cell = NSTableCellView()
        let icon = NSImageView(image: item.icon ?? NSImage())
        let text = NSTextField(labelWithString: item.text)
        text.lineBreakMode = .byTruncatingTail
        cell.imageView = icon
        cell.textField = text
        let stack = NSStackView(views: [icon, text])
        stack.spacing = 6
        icon.widthAnchor.constraint(equalToConstant: 18).isActive = true
        cell.fill(with: stack, insets: .init(top: 0, left: 4, bottom: 0, right: 4))
        cell.setAccessibilityIdentifier(item.automationId)
        cell.setAccessibilityLabel(item.text)
        return cell
    }

    // Clicks and arrow keys both change the selection, which opens the page.
    func tableViewSelectionDidChange(_ notification: Notification) {
        let row = settingsSidebar.selectedRow
        guard viewModel.navigationItems.indices.contains(row) else { return }
        let item = viewModel.navigationItems[row]
        viewModel.clearSearch()
        guard viewModel.selectedPage != item.pageKind else { return }
        viewModel.setSelectedPage(item.pageKind)
        settingsContentScrollViewer.documentView?.scroll(.zero)
        navigateToPage(item.pageKind)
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
        let cards = viewModel.searchResults.map { result in
            let card = SettingsCard(header: result.headerText, description: result.displayPath)
            card.onClick = { [weak self] in self?.jumpToSearchResult(result) }
            return card
        }
        if !cards.isEmpty {
            let group = SettingsGroup(cards)
            searchResultsList.addArrangedSubview(group)
            group.widthAnchor.constraint(equalTo: searchResultsList.widthAnchor).isActive = true
        }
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
