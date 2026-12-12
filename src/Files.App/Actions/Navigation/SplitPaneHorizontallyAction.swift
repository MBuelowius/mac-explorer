// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct SplitPaneHorizontallyAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "SplitPaneHorizontally".getLocalizedResource() }

    var description: String { "SplitPaneHorizontallyDescription".getLocalizedResource() }

    var category: ActionCategory { .dualPane }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Panes.Horizontal") }

    var hotKey: HotKey { HotKey(.h, .altShift) }

    var isExecutable: Bool {
        content.isMultiPaneAvailable && !content.isMultiPaneActive
    }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        page.paneHolder?.openSecondaryPane(page.workingDirectory ?? "", arrangement: .horizontal)
    }
}
