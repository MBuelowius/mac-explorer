// Copyright (c) Files Community
// Licensed under the MIT License.

final class SetAsAppBackgroundAction: BaseSetAsAction {
    override var label: String { "Application".getLocalizedResource() }

    override var description: String { "SetAsAppBackgroundDescription".getLocalizedResource() }

    override var extendedLabel: String { "SetAsAppBackground".getLocalizedResource() }

    override var accessKey: String { "A" }

    override var glyph: RichGlyph { RichGlyph("\u{E91B}") }

    override var isExecutable: Bool {
        super.isExecutable && content.selectedItem != nil
    }

    override func executeAsync(_ parameter: Any?) async throws {
        guard let path = content.selectedItem?.itemPath else { return }
        ioc.getRequiredService(IAppearanceSettingsService.self).appThemeBackgroundImageSource = path
    }
}
