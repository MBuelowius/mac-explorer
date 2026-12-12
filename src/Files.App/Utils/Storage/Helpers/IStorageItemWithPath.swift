// Copyright (c) Files Community
// Licensed under the MIT License.

protocol IStorageItemWithPath: Sendable {
    var name: String { get }
    var path: String { get }
    var item: (any IStorageItem)? { get }
    var itemType: FilesystemItemType { get }
}
