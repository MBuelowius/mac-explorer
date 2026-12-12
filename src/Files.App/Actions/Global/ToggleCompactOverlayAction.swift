// Copyright (c) Files Community
// Licensed under the MIT License.

struct ToggleCompactOverlayAction: IToggleAction {
    unowned let ioc: Ioc

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    var label: String { "ToggleCompactOverlay".getLocalizedResource() }

    var description: String { "ToggleCompactOverlayDescription".getLocalizedResource() }

    var category: ActionCategory { .window }

    var hotKey: HotKey { HotKey(.f12) }

    var isExecutable: Bool {
        window.window != nil && !window.isFullScreen
    }

    var isOn: Bool { window.isCompactOverlay }

    func executeAsync(_ parameter: Any?) async throws {
        window.setCompactOverlay(!isOn)
    }
}
