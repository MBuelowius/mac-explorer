// Copyright (c) Files Community
// Licensed under the MIT License.

struct OpenSettingsAction: IAction {
    unowned let ioc: Ioc

    private var tabs: any IMultitaskingContext { ioc.getRequiredService(IMultitaskingContext.self) }

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    var label: String { "Settings".getLocalizedResource() }

    var description: String { "OpenSettingsDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Settings") }

    var hotKey: HotKey { HotKey(.oemComma, .ctrl) }

    var isExecutable: Bool {
        tabs.control != nil && window.canShowDialog
    }

    func executeAsync(_ parameter: Any?) async throws {
        guard let control = tabs.control else { return }
        let page = await control.addNewTab(nil, select: true)
        page?.navigateToSettings(parameter as? String)
    }
}
