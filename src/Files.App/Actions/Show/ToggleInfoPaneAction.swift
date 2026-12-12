// Copyright (c) Files Community
// Licensed under the MIT License.

struct ToggleInfoPaneAction: IToggleAction {
    unowned let ioc: Ioc

    private var info: any IInfoPaneSettingsService { ioc.getRequiredService(IInfoPaneSettingsService.self) }

    var label: String { "ToggleInfoPane".getLocalizedResource() }

    var description: String { "ToggleInfoPaneDescription".getLocalizedResource() }

    var category: ActionCategory { .show }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.PanelRight") }

    var hotKey: HotKey { HotKey(.i, .ctrlAlt) }

    var isOn: Bool { info.isInfoPaneEnabled }

    func executeAsync(_ parameter: Any?) async throws {
        info.isInfoPaneEnabled = !isOn
    }
}
