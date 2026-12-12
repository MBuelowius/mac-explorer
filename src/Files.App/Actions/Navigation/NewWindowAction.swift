// Copyright (c) Files Community
// Licensed under the MIT License.

struct NewWindowAction: IAction {
    unowned let ioc: Ioc

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    var label: String { "NewWindow".getLocalizedResource() }

    var description: String { "NewWindowDescription".getLocalizedResource() }

    var category: ActionCategory { .navigation }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.New.Window") }

    var hotKey: HotKey { HotKey(.n, .ctrl) }

    var isExecutable: Bool {
        window.canOpenNewWindow
    }

    func executeAsync(_ parameter: Any?) async throws {
        await window.openNewWindow(nil)
    }
}
