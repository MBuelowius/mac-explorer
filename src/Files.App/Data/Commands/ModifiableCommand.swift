// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
final class ModifiableCommand: IRichCommand {
    private let baseCommand: any IRichCommand
    private let modifiedCommands: [KeyModifiers: any IRichCommand]

    init(_ baseCommand: any IRichCommand, modifiedCommands: [KeyModifiers: any IRichCommand]) {
        self.baseCommand = baseCommand
        self.modifiedCommands = modifiedCommands
    }

    var code: CommandCodes { baseCommand.code }
    var label: String { baseCommand.label }
    var extendedLabel: String { baseCommand.extendedLabel }
    var description: String { baseCommand.description }
    var glyph: RichGlyph { baseCommand.glyph }
    var accessKey: String { baseCommand.accessKey }
    var defaultHotKeys: HotKeyCollection { baseCommand.defaultHotKeys }
    var isCustomHotKeys: Bool { baseCommand.isCustomHotKeys }
    var isToggle: Bool { baseCommand.isToggle }
    var isOn: Bool { baseCommand.isOn }
    var isExecutable: Bool { baseCommand.isExecutable }
    var isAccessibleGlobally: Bool { baseCommand.isAccessibleGlobally }
    var automationId: String { baseCommand.automationId }
    var category: ActionCategory { baseCommand.category }

    var hotKeys: HotKeyCollection {
        get { baseCommand.hotKeys }
        set { baseCommand.hotKeys = newValue }
    }

    func executeAsync(_ parameter: Any?) async throws {
        let modified = modifiedCommands[HotKeyHelpers.getCurrentKeyModifiers()]
        let command = modified.flatMap { $0.isExecutable ? $0 : nil } ?? baseCommand
        try await command.executeAsync(parameter)
    }

    func setIsOn(_ isOn: Bool) async throws { try await baseCommand.setIsOn(isOn) }
}
