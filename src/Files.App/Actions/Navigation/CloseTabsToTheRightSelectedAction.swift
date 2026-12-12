// Copyright (c) Files Community
// Licensed under the MIT License.

final class CloseTabsToTheRightSelectedAction: CloseTabBaseAction {
    override var label: String { "CloseTabsToTheRight".getLocalizedResource() }

    override var description: String { "CloseTabsToTheRightSelectedDescription".getLocalizedResource() }

    override var isExecutable: Bool {
        tabs.selectedTabIndex.map { $0 < tabs.tabCount - 1 } == true
    }

    override func executeAsync(_ parameter: Any?) async throws {
        guard let control = tabs.control, let index = tabs.selectedTabIndex else { return }
        for item in control.items.dropFirst(index + 1).reversed() { control.closeTab(item) }
    }
}
