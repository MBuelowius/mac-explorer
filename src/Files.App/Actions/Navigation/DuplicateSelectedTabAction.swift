// Copyright (c) Files Community
// Licensed under the MIT License.

struct DuplicateSelectedTabAction: IAction {
    unowned let ioc: Ioc

    private var tabs: any IMultitaskingContext { ioc.getRequiredService(IMultitaskingContext.self) }

    var label: String { "DuplicateTab".getLocalizedResource() }

    var description: String { "DuplicateSelectedTabDescription".getLocalizedResource() }

    var category: ActionCategory { .navigation }

    var hotKey: HotKey { HotKey(.k, .ctrlShift) }

    var isExecutable: Bool {
        tabs.selectedTabItem != nil
    }

    func executeAsync(_ parameter: Any?) async throws {
        guard let index = tabs.selectedTabIndex else { return }
        await tabs.control?.duplicateTab(at: index)
    }
}
