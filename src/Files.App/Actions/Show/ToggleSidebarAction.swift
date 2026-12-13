// Copyright (c) Files Community
// Licensed under the MIT License.

struct ToggleSidebarAction: IToggleAction {
    unowned let ioc: Ioc

    private var appearance: any IAppearanceSettingsService { ioc.getRequiredService(IAppearanceSettingsService.self) }

    private var sidebar: any ISidebarContext { ioc.getRequiredService(ISidebarContext.self) }

    var label: String { "ToggleSidebar".getLocalizedResource() }

    var description: String { "ToggleSidebarDescription".getLocalizedResource() }

    var category: ActionCategory { .show }

    // macOS: Ctrl+B -> Control+Cmd+S, Finder's Show Sidebar.
    var hotKey: HotKey { HotKey(.s, [.ctrl, .control]) }

    var isExecutable: Bool {
        sidebar.canToggleSidebar
    }

    var isOn: Bool { appearance.isSidebarOpen }

    // macOS: WinUI sidebar display mode -> the AppKit shell’s sidebar visibility preference.
    func executeAsync(_ parameter: Any?) async throws {
        appearance.isSidebarOpen = !isOn
    }
}
