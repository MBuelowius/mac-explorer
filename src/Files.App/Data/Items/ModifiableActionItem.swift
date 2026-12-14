// Copyright (c) Files Community
// Licensed under the MIT License.

// ponytail: upstream's IsCommandParameterSupported, CommandParameter, IsValidKeyBinding and IsInEditMode are left out;
// nothing reads them since key bindings are edited in KeyBindingEditorDialog.
@MainActor
final class ModifiableActionItem {
    let commandCode: CommandCodes
    let commandLabel: String
    let commandDescription: String
    let defaultKeyBindings: HotKeyCollection
    var previousKeyBinding: HotKey
    var localizedKeyBindingLabel: String
    var isDefinedByDefault: Bool
    var keyBinding: HotKey { didSet { localizedKeyBindingLabel = keyBinding.localizedLabel } }
    var keyBindings: HotKeyCollection { HotKeyCollection(keyBinding) }

    init(commandCode: CommandCodes, commandLabel: String, commandDescription: String, keyBinding: HotKey = .none,
         defaultKeyBindings: HotKeyCollection, previousKeyBinding: HotKey = .none, isDefinedByDefault: Bool = false) {
        self.commandCode = commandCode
        self.commandLabel = commandLabel
        self.commandDescription = commandDescription
        self.keyBinding = keyBinding
        self.defaultKeyBindings = defaultKeyBindings
        self.previousKeyBinding = previousKeyBinding
        self.isDefinedByDefault = isDefinedByDefault
        localizedKeyBindingLabel = keyBinding.localizedLabel
    }
}
