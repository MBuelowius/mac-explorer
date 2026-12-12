// Copyright (c) Files Community
// Licensed under the MIT License.

struct ToggleFilterHeaderAction: IToggleAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var general: any IGeneralSettingsService { ioc.getRequiredService(IGeneralSettingsService.self) }

    var label: String { "ToggleFilterHeader".getLocalizedResource() }

    var description: String { "ToggleFilterHeaderDescription".getLocalizedResource() }

    var category: ActionCategory { .show }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Filter") }

    var hotKey: HotKey { HotKey(.f, .ctrlShift) }

    var isOn: Bool { general.showFilterHeader }

    func executeAsync(_ parameter: Any?) async throws {
        general.showFilterHeader = !isOn
        if isOn {
            content.shellPage?.focusFilterHeader()
        } else {
            content.shellPage?.paneHolder?.focusActivePane()
        }
    }
}
