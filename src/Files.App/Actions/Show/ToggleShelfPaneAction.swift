// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct ToggleShelfPaneAction: IToggleAction {
    unowned let ioc: Ioc

    private var general: any IGeneralSettingsService { ioc.getRequiredService(IGeneralSettingsService.self) }

    var label: String { "ToggleShelfPane".getLocalizedResource() }

    var description: String { "ToggleShelfPaneDescription".getLocalizedResource() }

    var category: ActionCategory { .show }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Shelf") }

    var isAccessibleGlobally: Bool { _isDebugAssertConfiguration() }

    var isExecutable: Bool {
        _isDebugAssertConfiguration()
    }

    var isOn: Bool { general.showShelfPane }

    func executeAsync(_ parameter: Any?) async throws {
        general.showShelfPane = !isOn
    }
}
