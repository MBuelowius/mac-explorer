// Copyright (c) Files Community
// Licensed under the MIT License.

struct NextTabAction: IAction {
    unowned let ioc: Ioc

    private var tabs: any IMultitaskingContext { ioc.getRequiredService(IMultitaskingContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "NextTab".getLocalizedResource() }

    var description: String { "NextTabDescription".getLocalizedResource() }

    var category: ActionCategory { .navigation }

    // macOS: Ctrl+Tab stays on Control; Cmd+Tab is the system app switcher.
    var hotKey: HotKey { HotKey(.tab, .control) }

    var isExecutable: Bool {
        tabs.tabCount > 1 && tabs.currentTabIndex != nil
    }

    func executeAsync(_ parameter: Any?) async throws {
        guard let control = tabs.control, let index = tabs.currentTabIndex, !control.items.isEmpty else { return }
        await control.selectTab(at: (index + 1) % control.items.count)
        content.shellPage?.paneHolder?.focusActivePane()
    }
}
