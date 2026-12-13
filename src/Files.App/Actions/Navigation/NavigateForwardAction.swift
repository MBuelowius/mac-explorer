// Copyright (c) Files Community
// Licensed under the MIT License.

struct NavigateForwardAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Forward".getLocalizedResource() }

    var description: String { "NavigateForwardDescription".getLocalizedResource() }

    var category: ActionCategory { .navigation }

    var glyph: RichGlyph { RichGlyph("\u{E72A}") }

    // macOS: Alt+Right -> Cmd+] (Finder); Option-Right moves the caret by word.
    var hotKey: HotKey { HotKey(.oem6, .ctrl) }

    var secondHotKey: HotKey { HotKey(.mouse5) }

    var mediaHotKey: HotKey { .none }

    var isExecutable: Bool {
        content.canGoForward
    }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.forwardClick()
    }
}
