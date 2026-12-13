// Copyright (c) Files Community
// Licensed under the MIT License.

struct PreviousTabAction: IAction {
    unowned let ioc: Ioc

    private var tabs: any IMultitaskingContext { ioc.getRequiredService(IMultitaskingContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "PreviousTab".getLocalizedResource() }

    var description: String { "PreviousTabDescription".getLocalizedResource() }

    var category: ActionCategory { .navigation }

    // macOS: Ctrl+Shift+Tab stays on Control; Cmd+Shift+Tab is the system app switcher.
    var hotKey: HotKey { HotKey(.tab, [.control, .shift]) }

    var isExecutable: Bool {
        tabs.tabCount > 1 && tabs.currentTabIndex != nil
    }

    func executeAsync(_ parameter: Any?) async throws {
        guard let control = tabs.control, let index = tabs.currentTabIndex, !control.items.isEmpty else { return }
        await control.selectTab(at: (index + control.items.count - 1) % control.items.count)
        content.shellPage?.paneHolder?.focusActivePane()
    }
}
