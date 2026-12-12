// Copyright (c) Files Community
// Licensed under the MIT License.

final class CloseTabsToTheLeftSelectedAction: CloseTabBaseAction {
    override var label: String { "CloseTabsToTheLeft".getLocalizedResource() }

    override var description: String { "CloseTabsToTheLeftSelectedDescription".getLocalizedResource() }

    override var isExecutable: Bool {
        tabs.selectedTabIndex.map { $0 > 0 } == true
    }

    override func executeAsync(_ parameter: Any?) async throws {
        guard let control = tabs.control, let index = tabs.selectedTabIndex else { return }
        for item in control.items.prefix(index).reversed() { control.closeTab(item) }
    }
}
