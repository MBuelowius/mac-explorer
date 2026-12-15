// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesShared

@MainActor
final class AddItemDialogViewModel {
    private(set) var addItemsList: [AddItemDialogListItemViewModel] = []
    var resultType = AddItemDialogResultModel(itemType: .cancel)

    func addItemsToList(_ itemTypes: [ShellNewEntry]?) {
        addItemsList = [
            AddItemDialogListItemViewModel(header: "Folder".getLocalizedResource(), subHeader: "AddDialogListFolderSubHeader".getLocalizedResource(),
                                           glyph: "folder", itemResult: AddItemDialogResultModel(itemType: .folder)),
            AddItemDialogListItemViewModel(header: "File".getLocalizedResource(), subHeader: "AddDialogListFileSubHeader".getLocalizedResource(),
                                           glyph: "doc", itemResult: AddItemDialogResultModel(itemType: .file)),
            AddItemDialogListItemViewModel(header: "Shortcut".getLocalizedResource(), subHeader: "AddDialogListShortcutSubHeader".getLocalizedResource(),
                                           glyph: "arrowshape.turn.up.right", itemResult: AddItemDialogResultModel(itemType: .shortcut))
        ]
        // macOS: IImageService icon data -> the template file's own icon from NSWorkspace.
        addItemsList += (itemTypes ?? []).map { itemType in
            AddItemDialogListItemViewModel(
                header: itemType.name, subHeader: itemType.extension,
                icon: itemType.template.map { NSWorkspace.shared.icon(forFile: $0) },
                itemResult: AddItemDialogResultModel(itemType: .file, itemInfo: itemType))
        }
    }
}
