// Copyright (c) Files Community
// Licensed under the MIT License.

struct NavigateHomeAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "Home".getLocalizedResource() }

    var description: String { "NavigateHomeDescription".getLocalizedResource() }

    var category: ActionCategory { .navigation }

    var glyph: RichGlyph { RichGlyph("\u{E80F}") }

    var isExecutable: Bool {
        content.shellPage != nil && content.pageType != .home
    }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.navigateHome()
    }
}
