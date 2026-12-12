// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

final class CloseAllTabsAction: CloseTabBaseAction {
    override var label: String { "CloseAllTabs".getLocalizedResource() }

    override var description: String { "CloseAllTabsDescription".getLocalizedResource() }

    override var hotKey: HotKey { HotKey(.w, .ctrlShift) }

    override var isExecutable: Bool {
        tabs.currentTabItem != nil
    }

    override func executeAsync(_ parameter: Any?) async throws {
        guard let control = tabs.control else { return }
        for item in control.items.reversed() { control.closeTab(item) }
    }
}
