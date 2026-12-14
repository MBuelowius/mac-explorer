// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage
import FilesShared
import Foundation

@MainActor
enum UniversalStorageEnumerator {
    static func listEntries(
        _ rootFolder: any BaseStorageFolder,
        showHidden: Bool? = nil, showDotFiles: Bool? = nil, countLimit: Int = -1,
        intermediateAction: (([ListedItem]) async -> Void)? = nil
    ) async throws -> [ListedItem] {
        try Task.checkCancellation()
        guard countLimit != 0 else { return [] }
        let preferences = Ioc.default.getService(IFoldersSettingsService.self)
        let showHidden = showHidden ?? preferences?.showHiddenItems ?? true
        let showDotFiles = showDotFiles ?? preferences?.showDotFiles ?? true
        let sizeProvider = Ioc.default.getService(ISizeProvider.self)
        let calculateFolderSizes = preferences?.calculateFolderSizes == true
        // Only iCloud folders read per-item status; asking every local item costs a metadata call each.
        let isCloudFolder = !rootFolder.path.isEmpty && CloudDriveSyncStatus(path: rootFolder.path).isCloud

        return try await withThrowingTaskGroup(of: Void.self) { @MainActor sizeTasks in
            var batch: [ListedItem] = []
            var batchLimit = 8
            var count = 0
            var activeSizeTasks = 0

            @MainActor func append(_ item: any IStorageItem) async throws {
                guard (showHidden || !item.attributes.isHidden), (showDotFiles || !item.name.hasPrefix(".")) else { return }
                let listed: ListedItem
                if let folder = item as? any BaseStorageFolder {
                    listed = addFolderAsync(folder)
                } else if let file = item as? any BaseStorageFile {
                    listed = addFileAsync(file)
                } else {
                    return
                }

                if isCloudFolder, let path = listed.itemPath {
                    listed.syncStatusUI = CloudDriveSyncStatusUI(syncStatus: CloudDriveSyncStatus(path: path))
                }
                batch.append(listed)
                count += 1
                if let path = listed.itemPath, listed.isFolder, !listed.isDriveRoot, item.storable != nil, let sizeProvider {
                    if let size = sizeProvider.tryGetSize(path) {
                        listed.fileSizeBytes = size
                        listed.isSizeKnown = true
                    }
                    if calculateFolderSizes {
                        if activeSizeTasks >= 8 {
                            _ = try await sizeTasks.next()
                            activeSizeTasks -= 1
                        }
                        sizeTasks.addTask {
                            do { try await listed.calculateSize(using: sizeProvider) }
                            catch is CancellationError { throw CancellationError() }
                            catch {
                                FileLoggerProvider().createLogger("Storage").warning("Could not calculate a folder size")
                            }
                        }
                        activeSizeTasks += 1
                    }
                }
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
                        try await append(SystemStorageFolder(folder))
                    } else if let file = entry as? MacOSFile {
                        try await append(NativeStorageFile(file))
                    }
                    if countLimit >= 0 && count >= countLimit { break }
                }
            } else {
                for item in try await rootFolder.getItemsAsync(startIndex: 0, maxItemsToRetrieve: .max) {
                    try Task.checkCancellation()
                    try await append(item)
                    if countLimit >= 0 && count >= countLimit { break }
                }
            }
            try await sizeTasks.waitForAll()
            try Task.checkCancellation()
            return batch
        }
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
        if let trash = Ioc.default.getService(IStorageTrashBinService.self),
           !item.path.isEmpty, trash.isUnderTrashBin(item.path) {
            let recycled = RecycleBinItem(folderRelativeId: item.folderRelativeId)
            let url = URL(fileURLWithPath: item.path)
            recycled.itemOriginalPath = trash.originalPath(for: url)
            recycled.itemDateDeletedReal = trash.dateDeleted(for: url)
            result = recycled
        } else if attributes.isAlias || attributes.isSymbolicLink {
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
        if item.storable != nil {
            result.fileTags = (try? FileTagsHelper.readFileTag(item.path)) ?? []
        }
        let preferences = Ioc.default.getService(IFoldersSettingsService.self)
        result.needsDelayedThumbnailLoad = !attributes.isDirectory && (preferences?.showThumbnails ?? true)
        result.opacity = attributes.isHidden ? 0.4 : 1
        result.itemNameRaw = attributes.isDirectory ? item.displayName : item.name
        result.itemPath = item.path.isEmpty ? nil : item.path
        result.itemType = item.displayType
        result.itemDateModifiedReal = properties.dateModified
        result.itemDateCreatedReal = properties.dateCreated
        result.itemDateAccessedReal = properties.dateAccessed
        if !attributes.isDirectory, let size = properties.size {
            result.fileSizeBytes = size
            result.isSizeKnown = true
        }
        return result
    }
}
