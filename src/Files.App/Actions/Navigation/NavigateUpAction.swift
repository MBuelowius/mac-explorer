// Copyright (c) Files Community
// Licensed under the MIT License.

struct NavigateUpAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Up".getLocalizedResource() }

    var description: String { "NavigateUpDescription".getLocalizedResource() }

    var category: ActionCategory { .navigation }

    var glyph: RichGlyph { RichGlyph("\u{E74A}") }

    // macOS: Alt+Up -> Cmd+Up, Finder's Enclosing Folder.
    var hotKey: HotKey { HotKey(.up, .ctrl) }

    var isExecutable: Bool {
        content.canNavigateToParent
    }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.upClick()
    }
}
