// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

final class SetDarkThemeAction: BaseAppThemeAction {
    override var label: String { "DarkThemeLabel".getLocalizedResource() }

    override var description: String { "SwitchToDarkThemeDescription".getLocalizedResource() }

    override var category: ActionCategory { .theme }

    override var glyph: RichGlyph { RichGlyph("\u{E790}") }

    override var isExecutable: Bool {
        theme.appThemeMode != .dark
    }

    override func executeAsync(_ parameter: Any?) async throws {
        theme.appThemeMode = .dark
    }
}
