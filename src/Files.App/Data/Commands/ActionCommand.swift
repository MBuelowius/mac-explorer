// Copyright (c) Files Community
// Licensed under the MIT License.

import Observation

@MainActor
@Observable
final class ActionCommand: IRichCommand {
    let code: CommandCodes
    let action: any IAction
    let defaultHotKeys: HotKeyCollection
    weak var contentPageContext: (any IContentPageContext)?

    var hotKeys: HotKeyCollection { didSet { isCustomHotKeys = true } }
    private(set) var isCustomHotKeys = false

    var label: String { action.label }
    var extendedLabel: String { action.extendedLabel }
    var description: String { action.description }
    var glyph: RichGlyph { action.glyph }
    var accessKey: String { action.accessKey }
    var automationId: String { action.automationId }
    var category: ActionCategory { action.category }
    var isToggle: Bool { action is any IToggleAction }
    var isOn: Bool { (action as? any IToggleAction)?.isOn == true }
    var isServiceAvailable: Bool { action.isServiceAvailable }
    var isExecutable: Bool { isServiceAvailable && isAvailableOnCurrentPage && action.isExecutable }

    private var isAvailableOnCurrentPage: Bool {
        guard let pageType = contentPageContext?.pageType, [.ftp, .zipFolder].contains(pageType) else { return true }
        switch code {
        case .refreshItems, .copyItemPath, .copyItemPathWithQuotes, .undo, .redo,
             .copyItemFromHome, .copyItemFromSidebar, .copyItemFromShelf, .cutItemFromShelf, .deleteItemFromShelf:
            return true
        case .openItemWithApplicationPicker, .openProperties, .openClassicProperties, .openFileLocation, .editInNotepad,
             .launchPreviewPopup, .playAll, .search, .layoutColumns:
            return false
        default:
            return ![.archive, .create, .fileSystem, .git, .image, .install, .run].contains(category)
        }
    }
    var isAccessibleGlobally: Bool { action.isAccessibleGlobally }

    init(_ code: CommandCodes, _ action: any IAction) {
        self.code = code
        self.action = action
        defaultHotKeys = HotKeyCollection(action.hotKey, action.secondHotKey, action.thirdHotKey, action.mediaHotKey)
        hotKeys = defaultHotKeys
    }

    func executeAsync(_ parameter: Any? = nil) async throws {
        if isExecutable { try await action.executeAsync(parameter) }
    }

    func applyKeyBindings(_ bindings: HotKeyCollection, isCustom: Bool) {
        hotKeys = bindings
        isCustomHotKeys = isCustom
    }
}
