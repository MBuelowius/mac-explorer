// Copyright (c) Files Community
// Licensed under the MIT License.

struct TogglePreviewPaneAction: IAction {
    unowned let ioc: Ioc

    private var info: any IInfoPaneSettingsService { ioc.getRequiredService(IInfoPaneSettingsService.self) }

    var label: String { "TogglePreviewPane".getLocalizedResource() }

    var description: String { "TogglePreviewPaneDescription".getLocalizedResource() }

    var category: ActionCategory { .show }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.PanelRight") }

    var isAccessibleGlobally: Bool { false }

    var isExecutable: Bool {
        info.isInfoPaneEnabled
    }

    func executeAsync(_ parameter: Any?) async throws {
        info.selectedTab = .preview
    }
}
