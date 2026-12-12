// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
protocol IListedItem: AnyObject {
    var name: String? { get }
    var itemNameRaw: String? { get set }
    var itemPath: String? { get set }
    var itemType: String? { get set }
    var primaryItemAttribute: StorageItemTypes { get set }
    var isHiddenItem: Bool { get set }
    var isFolder: Bool { get }
    var isShortcut: Bool { get }
    var isDriveRoot: Bool { get }
    var itemDateModifiedReal: Date? { get set }
    var itemDateCreatedReal: Date? { get set }
    var itemDateAccessedReal: Date? { get set }
    var fileExtension: String? { get set }
    var fileSize: String? { get }
    var fileSizeBytes: Int64 { get set }
    var fileTags: [String] { get set }
    var fileTagsUI: [TagViewModel]? { get }
    var isPinned: Bool { get }
    var fileImage: NSImage? { get set }
    var folderRelativeId: String? { get set }
    var itemFile: (any BaseStorageFile)? { get set }
    var containsFilesOrFolders: Bool { get set }
}

extension IListedItem {
    func getRequiredPath() throws -> String {
        guard let itemPath else { throw CocoaError(.fileReadInvalidFileName) }
        return itemPath
    }
}
