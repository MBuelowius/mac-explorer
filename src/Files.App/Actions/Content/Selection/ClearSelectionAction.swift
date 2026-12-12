// Copyright (c) Files Community
// Licensed under the MIT License.

struct ClearSelectionAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "ClearSelection".getLocalizedResource() }

    var description: String { "ClearSelectionDescription".getLocalizedResource() }

    var category: ActionCategory { .selection }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.SelectNone") }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.clearSelection()
    }
}
