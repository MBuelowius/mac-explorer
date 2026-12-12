// Copyright (c) Files Community
// Licensed under the MIT License.

struct SelectAllAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "SelectAll".getLocalizedResource() }

    var description: String { "SelectAllDescription".getLocalizedResource() }

    var category: ActionCategory { .selection }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.SelectAll") }

    var hotKey: HotKey { HotKey(.a, .ctrl) }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.selectAllItems()
    }
}
