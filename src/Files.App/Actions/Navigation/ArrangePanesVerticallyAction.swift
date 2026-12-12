// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct ArrangePanesVerticallyAction: IToggleAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var panes: any IMultiPanesContext { ioc.getRequiredService(IMultiPanesContext.self) }

    var label: String { "ArrangePanesVertically".getLocalizedResource() }

    var description: String { "ArrangePanesVerticallyDescription".getLocalizedResource() }

    var category: ActionCategory { .dualPane }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Panes.Vertical") }

    var isExecutable: Bool {
        content.isMultiPaneActive
    }

    var isOn: Bool { panes.shellPaneArrangement == .vertical }

    func executeAsync(_ parameter: Any?) async throws {
        content.shellPage?.paneHolder?.arrangePanes(.vertical)
    }
}
