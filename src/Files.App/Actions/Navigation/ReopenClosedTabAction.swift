// Copyright (c) Files Community
// Licensed under the MIT License.

struct ReopenClosedTabAction: IAction {
    unowned let ioc: Ioc

    private var tabs: any IMultitaskingContext { ioc.getRequiredService(IMultitaskingContext.self) }

    var label: String { "ReopenClosedTab".getLocalizedResource() }

    var description: String { "ReopenClosedTabDescription".getLocalizedResource() }

    var category: ActionCategory { .navigation }

    var hotKey: HotKey { HotKey(.t, .ctrlShift) }

    var isExecutable: Bool {
        tabs.control?.hasClosedTabs == true
    }

    func executeAsync(_ parameter: Any?) async throws {
        await tabs.control?.reopenClosedTabAsync()
    }
}
