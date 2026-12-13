// Copyright (c) Files Community
// Licensed under the MIT License.

struct ToggleFullScreenAction: IToggleAction {
    unowned let ioc: Ioc

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    var label: String { "FullScreen".getLocalizedResource() }

    var description: String { "ToggleFullScreenDescription".getLocalizedResource() }

    var category: ActionCategory { .window }

    // macOS: F11 is the system Show Desktop key -> Cmd+Control+F, the AppKit full-screen shortcut.
    var hotKey: HotKey { HotKey(.f, [.ctrl, .control]) }

    var isExecutable: Bool {
        window.window != nil
    }

    var isOn: Bool { window.isFullScreen }

    func executeAsync(_ parameter: Any?) async throws {
        window.toggleFullScreen()
    }
}
