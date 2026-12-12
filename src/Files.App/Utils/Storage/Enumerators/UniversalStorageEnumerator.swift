// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage
import Foundation

@MainActor
enum UniversalStorageEnumerator {
    static func listEntries(
        _ rootFolder: any BaseStorageFolder,
        showHidden: Bool = true, showDotFiles: Bool = true, countLimit: Int = -1,
        intermediateAction: (([ListedItem]) async -> Void)? = nil
    ) async throws -> [ListedItem] {
        try Task.checkCancellation()
        guard countLimit != 0 else { return [] }
        var batch: [ListedItem] = []
        var batchLimit = 8
        var count = 0

        func append(_ item: any IStorageItem, makeItem: () -> ListedItem) async {
            guard (showHidden || !item.attributes.isHidden), (showDotFiles || !item.name.hasPrefix(".")) else { return }
            batch.append(makeItem())
            count += 1
            if let intermediateAction, batch.count == batchLimit {
                await intermediateAction(batch)
                batch.removeAll(keepingCapacity: true)
                batchLimit = 300
            }
        }

        if let folder = rootFolder.folder {
            for try await entry in folder.getStorablesAsync() {
                try Task.checkCancellation()
                if let folder = entry as? MacOSFolder {
                    await append(SystemStorageFolder(folder)) { MacOSStorageEnumerator.getFolder(folder) }
                } else if let file = entry as? MacOSFile {
                    await append(NativeStorageFile(file)) { MacOSStorageEnumerator.getFile(file) }
                }
                if countLimit >= 0 && count >= countLimit { break }
            }
        } else {
            for item in try await rootFolder.getItemsAsync(startIndex: 0, maxItemsToRetrieve: .max) {
                try Task.checkCancellation()
                if let folder = item as? any BaseStorageFolder {
                    await append(folder) { addFolderAsync(folder) }
                } else if let file = item as? any BaseStorageFile {
                    await append(file) { addFileAsync(file) }
                }
                if countLimit >= 0 && count >= countLimit { break }
            }
        }
        try Task.checkCancellation()
        return batch
    }

    static func addFolderAsync(_ folder: any BaseStorageFolder) -> ListedItem {
        makeListedItem(folder)
    }

    static func addFileAsync(_ file: any BaseStorageFile) -> ListedItem {
        let item = makeListedItem(file)
        item.fileExtension = file.fileType
        item.itemFile = file
        return item
    }

    private static func makeListedItem(_ item: any IStorageItem) -> ListedItem {
        let attributes = item.attributes
        let result: ListedItem
        if attributes.isAlias || attributes.isSymbolicLink {
            let shortcut = ShortcutItem(folderRelativeId: item.folderRelativeId)
            shortcut.targetPath = item.storable?.targetPath
            result = shortcut
        } else {
            result = ListedItem(folderRelativeId: item.folderRelativeId)
        }
        let properties = item.basicProperties
        result.primaryItemAttribute = attributes.isDirectory ? .folder : .file
        result.isHiddenItem = attributes.isHidden
        result.isPackage = attributes.isPackage
        result.isAlias = attributes.isAlias
        result.isSymbolicLink = attributes.isSymbolicLink
        result.isDriveRoot = attributes.isVolume
        result.fileTags = attributes.tags
        result.opacity = attributes.isHidden ? 0.4 : 1
        result.itemNameRaw = attributes.isDirectory ? item.displayName : item.name
        result.itemPath = item.path.isEmpty ? nil : item.path
        result.itemType = item.displayType
        result.itemDateModifiedReal = properties.dateModified
        result.itemDateCreatedReal = properties.dateCreated
        result.itemDateAccessedReal = properties.dateAccessed
        result.fileSizeBytes = properties.size ?? 0
        result.isSizeKnown = properties.size != nil
        return result
    }
}
