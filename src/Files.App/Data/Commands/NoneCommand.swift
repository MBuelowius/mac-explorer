// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
final class NoneCommand: IRichCommand {
    let code = CommandCodes.none
    let label = ""
    let extendedLabel = ""
    let description = ""
    let glyph = RichGlyph.none
    let accessKey = ""
    let defaultHotKeys = HotKeyCollection.empty
    let isCustomHotKeys = false
    let isToggle = false
    let isOn = false
    let isExecutable = false
    let isAccessibleGlobally = false
    let automationId = ""
    let category = ActionCategory.unspecified

    var hotKeys: HotKeyCollection {
        get { .empty }
        set {}
    }

    func executeAsync(_ parameter: Any?) async throws {}
}
