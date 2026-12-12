// Copyright (c) Files Community
// Licensed under the MIT License.

struct RefreshItemsAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Refresh".getLocalizedResource() }

    var description: String { "RefreshItemsDescription".getLocalizedResource() }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph("\u{E72C}") }

    var hotKey: HotKey { HotKey(.r, .ctrl) }

    var secondHotKey: HotKey { HotKey(.f5) }

    var isExecutable: Bool {
        content.canRefresh
    }

    func executeAsync(_ parameter: Any?) async throws {
        await content.shellPage?.refreshClick()
    }
}
