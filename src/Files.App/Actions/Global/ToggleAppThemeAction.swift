// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

final class ToggleAppThemeAction: BaseAppThemeAction {
    override var label: String { "ToggleTheme".getLocalizedResource() }

    override var description: String { "ToggleThemeDescription".getLocalizedResource() }

    override var category: ActionCategory { .theme }

    override var glyph: RichGlyph { RichGlyph("\u{E790}") }

    override var hotKey: HotKey { HotKey(.t, .ctrlAlt) }

    override func executeAsync(_ parameter: Any?) async throws {
        theme.appThemeMode = effectiveTheme == .dark ? .light : .dark
    }
}
