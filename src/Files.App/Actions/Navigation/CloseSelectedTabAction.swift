// Copyright (c) Files Community
// Licensed under the MIT License.

final class CloseSelectedTabAction: CloseTabBaseAction {
    override var label: String { "CloseTab".getLocalizedResource() }

    override var description: String { "CloseSelectedTabDescription".getLocalizedResource() }

    override var glyph: RichGlyph { RichGlyph() }

    override var hotKey: HotKey { HotKey(.w, .ctrl) }

    override var secondHotKey: HotKey { HotKey(.f4, .ctrl) }

    override var isExecutable: Bool {
        tabs.currentTabItem != nil
    }

    override func executeAsync(_ parameter: Any?) async throws {
        if let item = tabs.currentTabItem { tabs.control?.closeTab(item) }
    }
}
