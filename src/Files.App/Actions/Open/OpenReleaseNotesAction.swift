// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct OpenReleaseNotesAction: IAction {
    unowned let ioc: Ioc

    private var tabs: any IMultitaskingContext { ioc.getRequiredService(IMultitaskingContext.self) }

    var label: String { "ReleaseNotes".getLocalizedResource() }

    var description: String { "ReleaseNotesDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.AppUpdatedBox") }

    var isExecutable: Bool {
        tabs.control?.areReleaseNotesAvailable == true
    }

    func executeAsync(_ parameter: Any?) async throws {
        guard let control = tabs.control else { return }
        let page = await control.addNewTab(nil, select: true)
        page?.navigateToReleaseNotes()
    }
}
