// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

struct StorageFolderWithPath: IStorageItemWithPath {
    let path: String
    let folder: (any BaseStorageFolder)?
    var item: (any IStorageItem)? { folder }
    var name: String { folder?.name ?? (path as NSString).lastPathComponent }
    var itemType: FilesystemItemType { .directory }

    init(_ folder: (any BaseStorageFolder)?, path: String) {
        self.folder = folder
        self.path = path
    }

    init(_ folder: any BaseStorageFolder) {
        self.init(folder, path: folder.path)
    }
}
