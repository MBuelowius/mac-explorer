// Copyright (c) Files Community
// Licensed under the MIT License.

struct EditPathAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "EditPath".getLocalizedResource() }

    var description: String { "EditPathDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Omnibar.Path") }

    var hotKey: HotKey { HotKey(.g, .ctrlShift) }

    var secondHotKey: HotKey { .none }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.editPath(initialText: nil)
    }
}
