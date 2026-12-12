// Copyright (c) Files Community
// Licensed under the MIT License.

struct ToggleDetailsPaneAction: IAction {
    unowned let ioc: Ioc

    private var info: any IInfoPaneSettingsService { ioc.getRequiredService(IInfoPaneSettingsService.self) }

    var label: String { "ToggleDetailsPane".getLocalizedResource() }

    var description: String { "ToggleDetailsPaneDescription".getLocalizedResource() }

    var category: ActionCategory { .show }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.PanelRight") }

    var isAccessibleGlobally: Bool { false }

    var isExecutable: Bool {
        info.isInfoPaneEnabled
    }

    func executeAsync(_ parameter: Any?) async throws {
        info.selectedTab = .details
    }
}
