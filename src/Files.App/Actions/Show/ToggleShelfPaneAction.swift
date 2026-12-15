// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct ToggleShelfPaneAction: IToggleAction {
    unowned let ioc: Ioc

    private var general: any IGeneralSettingsService { ioc.getRequiredService(IGeneralSettingsService.self) }

    var label: String { "ToggleShelfPane".getLocalizedResource() }

    var description: String { "ToggleShelfPaneDescription".getLocalizedResource() }

    var category: ActionCategory { .show }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Shelf") }

    // Upstream limits the shelf to Dev builds until the feature is ready ("TODO Remove IsExecutable when shelf feature is
    // ready"); the port's shelf collects and hands out items, so the toggle is available in every build.

    var isOn: Bool { general.showShelfPane }

    func executeAsync(_ parameter: Any?) async throws {
        general.showShelfPane = !isOn
    }
}
