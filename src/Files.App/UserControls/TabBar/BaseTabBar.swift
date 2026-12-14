// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
class BaseTabBar: NSView, ITabBar {
    let propertyChanged = PassthroughSubject<String, Never>()
    let sessionChanged = PassthroughSubject<Void, Never>()
    private(set) var items: [TabBarItem] = []
    private(set) var currentTabIndex: Int?
    private weak var contextTab: TabBarItem?
    private var closedTabs: [TabBarItemParameter] = []
    private var observations: [ObjectIdentifier: AnyCancellable] = [:]
    private var paneObservations: [ObjectIdentifier: AnyCancellable] = [:]
    let general = Ioc.default.getRequiredService(IGeneralSettingsService.self)
    let commands = Ioc.default.getRequiredService(ICommandManager.self)

    var selectedTabIndex: Int? {
        guard let contextTab else { return currentTabIndex }
        return items.firstIndex { $0 === contextTab } ?? currentTabIndex
    }
    var hasClosedTabs: Bool { !closedTabs.isEmpty }
    var areReleaseNotesAvailable: Bool { BaseShellPage.pageInitializers[.releaseNotes] != nil }
    var currentTab: TabBarItem? { currentTabIndex.map { items[$0] } }

    func setContextTab(_ item: TabBarItem?) {
        contextTab = item
        propertyChanged.send("selectedTabIndex")
    }

    func selectTab(at index: Int) async {
        guard items.indices.contains(index) else { return }
        select(items[index])
    }

    private func select(_ item: TabBarItem) {
        guard let index = items.firstIndex(where: { $0 === item }) else { return }
        currentTabIndex = index
        setContextTab(nil)
        propertyChanged.send("currentTabIndex")
        sessionChanged.send()
    }

    func addNewTab(_ path: String?, select: Bool) async -> (any IShellPage)? {
        let session = TabBarItemParameter(
            leftPane: path ?? "Home",
            rightPane: general.alwaysOpenDualPaneInNewTab && (window?.frame.width ?? 1000) > 750 ? "Home" : nil,
            arrangement: general.shellPaneArrangementOption, activePane: 0
        )
        return addTab(session, select: select).contentFrame?.activePane
    }

    @discardableResult
    func addTab(_ session: TabBarItemParameter, select: Bool, at index: Int? = nil) -> TabBarItem {
        let primary = ModernShellPage(history: .init(ShellViewModel.location(for: session.leftPane) ?? .home))
        let secondary = session.rightPane.map { ModernShellPage(history: .init(ShellViewModel.location(for: $0) ?? .home)) }
        let page = ShellPanesPage(primary: primary, secondary: secondary, arrangement: session.arrangement, selectedPane: session.activePane)
        return insert(page, select: select, at: index)
    }

    @discardableResult
    private func insert(_ page: ShellPanesPage, select shouldSelect: Bool, at index: Int? = nil) -> TabBarItem {
        let previous = currentTab
        let item = TabBarItem(contentFrame: page)
        items.insert(item, at: index ?? items.endIndex)
        let identity = ObjectIdentifier(item)
        observations[identity] = item.changed.sink { [weak self] in
            self?.propertyChanged.send("tabHeader")
            self?.sessionChanged.send()
        }
        paneObservations[identity] = page.propertyChanged.sink { [weak self] _ in self?.sessionChanged.send() }
        if shouldSelect || previous == nil {
            select(item)
        } else {
            currentTabIndex = items.firstIndex { $0 === previous }
        }
        propertyChanged.send("items")
        sessionChanged.send()
        return item
    }

    func duplicateTab(at index: Int) async {
        guard items.indices.contains(index), let page = items[index].contentFrame else { return }
        insert(page.duplicate(), select: true, at: index + 1)
    }

    func reopenClosedTabAsync() async {
        guard let session = closedTabs.popLast() else { return }
        addTab(session, select: true)
        propertyChanged.send("hasClosedTabs")
    }

    func pushRecentTabs(_ sessions: [TabBarItemParameter]) {
        closedTabs.append(contentsOf: sessions)
        propertyChanged.send("hasClosedTabs")
    }

    func closeTab(_ tabItem: TabBarItem) {
        guard items.contains(where: { $0 === tabItem }) else { return }
        if let session = tabItem.contentFrame?.session { pushRecentTabs([session]) }
        if items.count == 1 {
            window?.performClose(nil)
            return
        }
        removeTab(tabItem)
    }

    // TabView_TabDroppedOutside removes a torn-off tab without adding it to the recently closed tabs.
    func removeTab(_ tabItem: TabBarItem) {
        guard let index = items.firstIndex(where: { $0 === tabItem }) else { return }
        let previous = currentTab
        items.remove(at: index)
        observations.removeValue(forKey: ObjectIdentifier(tabItem))
        paneObservations.removeValue(forKey: ObjectIdentifier(tabItem))
        if previous === tabItem {
            self.select(items[min(index, items.count - 1)])
        } else {
            currentTabIndex = items.firstIndex { $0 === previous }
            if contextTab === tabItem { setContextTab(nil) }
        }
        propertyChanged.send("items")
        sessionChanged.send()
    }

    // TabView reorders its items while a tab is dragged along the strip.
    func moveTab(_ tabItem: TabBarItem, to index: Int) {
        guard let from = items.firstIndex(where: { $0 === tabItem }), from != index, items.indices.contains(index) else { return }
        let previous = currentTab
        items.insert(items.remove(at: from), at: index)
        currentTabIndex = items.firstIndex { $0 === previous }
        propertyChanged.send("items")
        propertyChanged.send("currentTabIndex")
        sessionChanged.send()
    }

    func selectNumberedTab(_ number: Int) -> Bool {
        let index = number == 9 ? items.count - 1 : number - 1
        guard items.indices.contains(index) else { return false }
        select(items[index])
        return true
    }
}
