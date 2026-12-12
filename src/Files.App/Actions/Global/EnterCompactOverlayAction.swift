// Copyright (c) Files Community
// Licensed under the MIT License.

struct EnterCompactOverlayAction: IAction {
    unowned let ioc: Ioc

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    var label: String { "EnterCompactOverlay".getLocalizedResource() }

    var description: String { "EnterCompactOverlayDescription".getLocalizedResource() }

    var category: ActionCategory { .window }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.CompactOverlay") }

    var hotKey: HotKey { HotKey(.up, .ctrlAlt) }

    var isExecutable: Bool {
        window.window != nil && !window.isCompactOverlay && !window.isFullScreen
    }

    func executeAsync(_ parameter: Any?) async throws {
        window.setCompactOverlay(true)
    }
}
