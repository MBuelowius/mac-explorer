// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
final class ModifiableCommandManager: IModifiableCommandManager {
    let none: any IRichCommand
    let pasteItem: any IRichCommand
    let deleteItem: any IRichCommand
    let openProperties: any IRichCommand

    init(commands: any ICommandManager) {
        none = commands.none
        pasteItem = ModifiableCommand(commands[.pasteItem], modifiedCommands: [.shift: commands[.pasteItemToSelection]])
        deleteItem = ModifiableCommand(commands[.deleteItem], modifiedCommands: [.shift: commands[.deleteItemPermanently]])
        openProperties = ModifiableCommand(commands[.openProperties], modifiedCommands: [.shift: commands[.openClassicProperties]])
    }

    var all: [any IRichCommand] { [none, pasteItem, deleteItem, openProperties] }

    subscript(code: CommandCodes) -> any IRichCommand {
        switch code {
        case .pasteItem: pasteItem
        case .deleteItem: deleteItem
        case .openProperties: openProperties
        default: none
        }
    }
}
