// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

final class SetDefaultThemeAction: BaseAppThemeAction {
    override var label: String { "DefaultTheme".getLocalizedResource() }

    override var description: String { "SwitchToDefaultThemeDescription".getLocalizedResource() }

    override var category: ActionCategory { .theme }

    override var glyph: RichGlyph { RichGlyph("\u{E790}") }

    override var isExecutable: Bool {
        theme.appThemeMode != .system
    }

    override func executeAsync(_ parameter: Any?) async throws {
        theme.appThemeMode = .system
    }
}
