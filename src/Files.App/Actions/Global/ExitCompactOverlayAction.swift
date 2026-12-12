// Copyright (c) Files Community
// Licensed under the MIT License.

struct ExitCompactOverlayAction: IAction {
    unowned let ioc: Ioc

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    var label: String { "ExitCompactOverlay".getLocalizedResource() }

    var description: String { "ExitCompactOverlayDescription".getLocalizedResource() }

    var category: ActionCategory { .window }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.CompactOverlayExit") }

    var hotKey: HotKey { HotKey(.down, .ctrlAlt) }

    var isExecutable: Bool {
        window.isCompactOverlay
    }

    func executeAsync(_ parameter: Any?) async throws {
        window.setCompactOverlay(false)
    }
}
