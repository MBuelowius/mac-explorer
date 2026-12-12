// Copyright (c) Files Community
// Licensed under the MIT License.

struct SearchAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Search".getLocalizedResource() }

    var description: String { "SearchDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Omnibar.Search") }

    var hotKey: HotKey { HotKey(.f, .ctrl) }

    var secondHotKey: HotKey { HotKey(.f3) }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.focusSearch()
    }
}
