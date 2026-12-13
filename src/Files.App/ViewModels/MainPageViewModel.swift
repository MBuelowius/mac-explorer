// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
final class MainPageViewModel {
    let appearance = Ioc.default.getRequiredService(IAppearanceSettingsService.self)
    private let general = Ioc.default.getRequiredService(IGeneralSettingsService.self)
    private let appSettings = Ioc.default.getRequiredService(IAppSettingsService.self)
    private let tabsContext = Ioc.default.getRequiredService(IMultitaskingContext.self)
    private var sessionChanges: AnyCancellable?

    func loadTabs(in tabBar: TabBar, initialPath: String?, restoreSession: Bool) {
        let previous = general.lastSessionTabList ?? []
        let savedIndex = previous.indices.contains(general.lastSessionSelectedTabIndex)
            ? general.lastSessionSelectedTabIndex : previous.count - 1
        if let initialPath {
            addPaths([initialPath], in: tabBar)
        } else if restoreSession {
            let explicitlyRestore = appSettings.restoreTabsOnStartup
            if explicitlyRestore { appSettings.restoreTabsOnStartup = false }
            if !explicitlyRestore && general.openSpecificPageOnStartup, let paths = general.tabsOnStartupList {
                addPaths(paths, in: tabBar)
            } else if explicitlyRestore || general.continueLastSessionOnStartUp {
                if previous.indices.contains(savedIndex), let focused = TabBarItemParameter.deserialize(previous[savedIndex]) {
                    tabBar.addTab(focused, select: true)
                }
                var insertionIndex = 0
                for (index, serialized) in previous.enumerated() where index != savedIndex {
                    guard let arguments = TabBarItemParameter.deserialize(serialized) else { continue }
                    tabBar.addTab(arguments, select: false, at: index < savedIndex ? insertionIndex : nil)
                    if index < savedIndex { insertionIndex += 1 }
                }
            } else {
                tabBar.pushRecentTabs(previous.compactMap(TabBarItemParameter.deserialize))
            }
        }
        if tabBar.items.isEmpty { addPaths(["Home"], in: tabBar) }
        sessionChanges = tabBar.sessionChanged.sink { [weak self, weak tabBar] in
            guard let self, let tabBar, tabsContext.control === tabBar else { return }
            saveSession(tabBar)
        }
    }

    func saveSession(_ tabBar: TabBar) {
        guard !tabBar.items.isEmpty else { return }
        let tabs = tabBar.items.compactMap { $0.contentFrame?.session.serialize() }
        if general.lastSessionTabList != tabs { general.lastSessionTabList = tabs }
        let selected = tabBar.currentTabIndex ?? 0
        if general.lastSessionSelectedTabIndex != selected { general.lastSessionSelectedTabIndex = selected }
    }

    private func addPaths(_ paths: [String], in tabBar: TabBar) {
        for path in paths {
            tabBar.addTab(.init(
                leftPane: path, rightPane: general.alwaysOpenDualPaneInNewTab ? "Home" : nil,
                arrangement: general.shellPaneArrangementOption, activePane: 0
            ), select: true)
        }
    }
}
