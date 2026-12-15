// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesShared

final class AddItemDialogResultModel {
    var itemType: AddItemDialogItemType
    var itemInfo: ShellNewEntry?

    init(itemType: AddItemDialogItemType, itemInfo: ShellNewEntry? = nil) {
        self.itemType = itemType
        self.itemInfo = itemInfo
    }
}
