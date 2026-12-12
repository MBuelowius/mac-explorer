// Copyright (c) Files Community
// Licensed under the MIT License.

struct NavigateBackAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Back".getLocalizedResource() }

    var description: String { "NavigateBackDescription".getLocalizedResource() }

    var category: ActionCategory { .navigation }

    var glyph: RichGlyph { RichGlyph("\u{E72B}") }

    var hotKey: HotKey { HotKey(.oem4, .ctrl) }

    var secondHotKey: HotKey { .none }

    var thirdHotKey: HotKey { HotKey(.mouse4) }

    var mediaHotKey: HotKey { .none }

    var isExecutable: Bool {
        content.canGoBack
    }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.backClick()
    }
}
