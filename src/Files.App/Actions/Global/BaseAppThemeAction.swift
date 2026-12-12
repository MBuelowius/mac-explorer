// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

@MainActor
class BaseAppThemeAction: IAction {
    unowned let ioc: Ioc
    var theme: any IAppThemeModeService { ioc.getRequiredService(IAppThemeModeService.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "" }
    var description: String { "" }
    var glyph: RichGlyph { .none }
    var category: ActionCategory { .theme }
    var hotKey: HotKey { .none }
    var isExecutable: Bool { true }

    // macOS: WinUI ActualTheme -> the current AppKit effective appearance.
    var effectiveTheme: AppThemeMode {
        if theme.appThemeMode != .system { return theme.appThemeMode }
        let window = ioc.getRequiredService(IWindowContext.self).window
        let appearance = window?.effectiveAppearance ?? NSApp?.effectiveAppearance
        return appearance?.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? .dark : .light
    }

    func executeAsync(_ parameter: Any?) async throws {}
}
