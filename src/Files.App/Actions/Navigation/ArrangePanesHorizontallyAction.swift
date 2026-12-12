// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct ArrangePanesHorizontallyAction: IToggleAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var panes: any IMultiPanesContext { ioc.getRequiredService(IMultiPanesContext.self) }

    var label: String { "ArrangePanesHorizontally".getLocalizedResource() }

    var description: String { "ArrangePanesHorizontallyDescription".getLocalizedResource() }

    var category: ActionCategory { .dualPane }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Panes.Horizontal") }

    var isExecutable: Bool {
        content.isMultiPaneActive
    }

    var isOn: Bool { panes.shellPaneArrangement == .horizontal }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.paneHolder?.arrangePanes(.horizontal)
    }
}
