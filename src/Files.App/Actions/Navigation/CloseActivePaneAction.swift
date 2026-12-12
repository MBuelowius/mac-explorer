// Copyright (c) Files Community
// Licensed under the MIT License.

struct CloseActivePaneAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "CloseActivePane".getLocalizedResource() }

    var description: String { "CloseActivePaneDescription".getLocalizedResource() }

    var category: ActionCategory { .dualPane }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.PanelLeftClose") }

    var hotKey: HotKey { HotKey(.w, .ctrlAltShift) }

    var isExecutable: Bool {
        content.isMultiPaneActive
    }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.paneHolder?.closeActivePane()
    }
}
