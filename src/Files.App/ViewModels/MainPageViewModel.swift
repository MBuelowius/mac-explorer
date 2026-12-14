// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
final class MainPageViewModel {
    // macOS: AppKit state restoration keeps each window's tabs and panes, beside the frame it saves itself.
    struct RestorableState: Equatable {
        let tabs: [String]
        let selectedIndex: Int
    }

    let appearance = Ioc.default.getRequiredService(IAppearanceSettingsService.self)
    private let general = Ioc.default.getRequiredService(IGeneralSettingsService.self)
    private let appSettings = Ioc.default.getRequiredService(IAppSettingsService.self)
    private let tabsContext = Ioc.default.getRequiredService(IMultitaskingContext.self)
    private var sessionChanges: AnyCancellable?

    func loadTabs(in tabBar: TabBar, initialPath: String?, restoreSession: Bool, restoredState: RestorableState?) {
        let previous = general.lastSessionTabList ?? []
        if let initialPath {
            addPaths([initialPath], in: tabBar)
        } else if let restoredState {
            restoreTabs(restoredState.tabs, selectedIndex: restoredState.selectedIndex, in: tabBar)
        } else if restoreSession {
            let explicitlyRestore = appSettings.restoreTabsOnStartup
            if explicitlyRestore { appSettings.restoreTabsOnStartup = false }
            if !explicitlyRestore && general.openSpecificPageOnStartup, let paths = general.tabsOnStartupList {
                addPaths(paths, in: tabBar)
            } else if explicitlyRestore {
                restoreTabs(previous, selectedIndex: general.lastSessionSelectedTabIndex, in: tabBar)
            } else if !general.continueLastSessionOnStartUp {
                tabBar.pushRecentTabs(previous.compactMap(TabBarItemParameter.deserialize))
            }
            // macOS: with "Continue where you left off" on, AppKit restored the windows before this one; a startup
            // window still opening means macOS closed them at quit (Close windows when quitting an application), so it starts on Home.
        }
        if tabBar.items.isEmpty { addPaths(["Home"], in: tabBar) }
        sessionChanges = tabBar.sessionChanged.sink { [weak self, weak tabBar] in
            guard let self, let tabBar else { return }
            tabBar.window?.invalidateRestorableState()
            if tabsContext.control === tabBar { saveSession(tabBar) }
        }
    }

    // LastSessionTabList still feeds Reopen closed tab when the startup option is off, and upstream's RestoreTabsOnStartup, which no port code sets yet.
    func saveSession(_ tabBar: TabBar) {
        guard let state = restorableState(of: tabBar) else { return }
        if general.lastSessionTabList != state.tabs { general.lastSessionTabList = state.tabs }
        if general.lastSessionSelectedTabIndex != state.selectedIndex { general.lastSessionSelectedTabIndex = state.selectedIndex }
    }

    func restorableState(of tabBar: TabBar) -> RestorableState? {
        guard !tabBar.items.isEmpty else { return nil }
        return .init(tabs: tabBar.items.compactMap { $0.contentFrame?.session.serialize() }, selectedIndex: tabBar.currentTabIndex ?? 0)
    }

    private func restoreTabs(_ tabs: [String], selectedIndex: Int, in tabBar: TabBar) {
        let savedIndex = tabs.indices.contains(selectedIndex) ? selectedIndex : tabs.count - 1
        if tabs.indices.contains(savedIndex), let focused = TabBarItemParameter.deserialize(tabs[savedIndex]) {
            tabBar.addTab(focused, select: true)
        }
        var insertionIndex = 0
        for (index, serialized) in tabs.enumerated() where index != savedIndex {
            guard let arguments = TabBarItemParameter.deserialize(serialized) else { continue }
            tabBar.addTab(arguments, select: false, at: index < savedIndex ? insertionIndex : nil)
            if index < savedIndex { insertionIndex += 1 }
        }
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

extension MainPageViewModel.RestorableState {
    init?(coder: NSCoder) {
        guard let tabs = coder.decodeArrayOfObjects(ofClass: NSString.self, forKey: "TabList") as? [String],
              !tabs.isEmpty else { return nil }
        self.init(tabs: tabs, selectedIndex: coder.decodeInteger(forKey: "SelectedTabIndex"))
    }

    func encode(with coder: NSCoder) {
        coder.encode(tabs as NSArray, forKey: "TabList")
        coder.encode(selectedIndex, forKey: "SelectedTabIndex")
    }
}
