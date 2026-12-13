// Copyright (c) Files Community
// Licensed under the MIT License.

struct NavigateBackAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Back".getLocalizedResource() }

    var description: String { "NavigateBackDescription".getLocalizedResource() }

    var category: ActionCategory { .navigation }

    var glyph: RichGlyph { RichGlyph("\u{E72B}") }

    // macOS: Alt+Left -> Cmd+[ (Finder); Option-Left moves the caret by word.
    var hotKey: HotKey { HotKey(.oem4, .ctrl) }

    // macOS: Backspace alone is the Mac Delete key; Finder gives it no Back meaning.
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
