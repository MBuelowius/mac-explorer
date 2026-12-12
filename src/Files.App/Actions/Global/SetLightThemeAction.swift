// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

final class SetLightThemeAction: BaseAppThemeAction {
    override var label: String { "LightThemeLabel".getLocalizedResource() }

    override var description: String { "SwitchToLightThemeDescription".getLocalizedResource() }

    override var category: ActionCategory { .theme }

    override var glyph: RichGlyph { RichGlyph("\u{E790}") }

    override var isExecutable: Bool {
        theme.appThemeMode != .light
    }

    override func executeAsync(_ parameter: Any?) async throws {
        theme.appThemeMode = .light
    }
}
