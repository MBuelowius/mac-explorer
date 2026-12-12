// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IModifiableCommandManager: AnyObject {
    subscript(code: CommandCodes) -> any IRichCommand { get }
    var all: [any IRichCommand] { get }
    var none: any IRichCommand { get }
    var pasteItem: any IRichCommand { get }
    var deleteItem: any IRichCommand { get }
    var openProperties: any IRichCommand { get }
}
