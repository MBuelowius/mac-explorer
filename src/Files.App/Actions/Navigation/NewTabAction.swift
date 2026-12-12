// Copyright (c) Files Community
// Licensed under the MIT License.

struct NewTabAction: IAction {
    unowned let ioc: Ioc

    private var tabs: any IMultitaskingContext { ioc.getRequiredService(IMultitaskingContext.self) }

    var label: String { "NewTab".getLocalizedResource() }

    var description: String { "NewTabDescription".getLocalizedResource() }

    var category: ActionCategory { .navigation }

    var hotKey: HotKey { HotKey(.t, .ctrl) }

    var isExecutable: Bool {
        tabs.control != nil
    }

    func executeAsync(_ parameter: Any?) async throws {
        await tabs.control?.addNewTab(nil, select: true)
    }
}
