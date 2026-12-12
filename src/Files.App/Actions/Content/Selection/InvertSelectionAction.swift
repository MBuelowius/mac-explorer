// Copyright (c) Files Community
// Licensed under the MIT License.

struct InvertSelectionAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "InvertSelection".getLocalizedResource() }

    var description: String { "InvertSelectionDescription".getLocalizedResource() }

    var category: ActionCategory { .selection }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.SelectInvert") }

    var isExecutable: Bool {
        content.shellPage != nil
    }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.invertSelection()
    }
}
