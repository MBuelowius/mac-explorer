// Copyright (c) Files Community
// Licensed under the MIT License.

final class CloseOtherTabsSelectedAction: CloseTabBaseAction {
    override var label: String { "CloseOtherTabs".getLocalizedResource() }

    override var description: String { "CloseOtherTabsSelectedDescription".getLocalizedResource() }

    override var isExecutable: Bool {
        super.isExecutable && tabs.selectedTabItem != nil
    }

    override func executeAsync(_ parameter: Any?) async throws {
        guard let control = tabs.control, let selected = tabs.selectedTabItem else { return }
        for item in control.items.reversed() where item !== selected { control.closeTab(item) }
    }
}
