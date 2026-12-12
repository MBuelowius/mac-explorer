// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
class CloseTabBaseAction: IAction {
    unowned let ioc: Ioc
    var tabs: any IMultitaskingContext { ioc.getRequiredService(IMultitaskingContext.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "" }
    var description: String { "" }
    var category: ActionCategory { .navigation }
    var glyph: RichGlyph { .none }
    var hotKey: HotKey { .none }
    var secondHotKey: HotKey { .none }
    var isExecutable: Bool { tabs.control != nil && tabs.tabCount > 1 }

    func executeAsync(_ parameter: Any?) async throws {}
}
