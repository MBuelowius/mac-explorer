// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage
import Foundation

protocol BaseStorageFolder: IBaseStorageFolder {
    var folder: MacOSFolder? { get }
}

extension BaseStorageFolder {
    var storable: MacOSStorable? { folder }
    var displayType: String { folder?.displayType ?? "Folder".getLocalizedResource() }

    func getItemAsync(_ name: String) async throws -> (any IStorageItem)? {
        let child = try await folder?.getFirstByNameAsync(name)
        if let file = child as? MacOSFile { return SystemStorageFile(file) }
        if let folder = child as? MacOSFolder { return SystemStorageFolder(folder) }
        return nil
    }

    func tryGetItemAsync(_ name: String) async throws -> (any IStorageItem)? {
        do { return try await getItemAsync(name) }
        catch is CancellationError { throw CancellationError() }
        catch { return nil }
    }

    func getItemsAsync(startIndex: Int = 0, maxItemsToRetrieve: Int = .max) async throws -> [any IStorageItem] {
        try Task.checkCancellation()
        guard let folder, maxItemsToRetrieve > 0 else { return [] }
        var skip = max(startIndex, 0)
        var items: [any IStorageItem] = []
        for try await item in folder.getStorablesAsync() {
            if skip > 0 {
                skip -= 1
                continue
            }
            if let file = item as? MacOSFile { items.append(SystemStorageFile(file)) }
            if let folder = item as? MacOSFolder { items.append(SystemStorageFolder(folder)) }
            if items.count == maxItemsToRetrieve { break }
        }
        try Task.checkCancellation()
        return items
    }

    func getFilesAsync() async throws -> [any BaseStorageFile] {
        try await getItemsAsync(startIndex: 0, maxItemsToRetrieve: .max).compactMap { $0 as? any BaseStorageFile }
    }

    func getFoldersAsync() async throws -> [any BaseStorageFolder] {
        try await getItemsAsync(startIndex: 0, maxItemsToRetrieve: .max).compactMap { $0 as? any BaseStorageFolder }
    }

    func getFileAsync(_ name: String) async throws -> (any BaseStorageFile)? {
        try await getItemAsync(name) as? any BaseStorageFile
    }

    func getFolderAsync(_ name: String) async throws -> (any BaseStorageFolder)? {
        try await getItemAsync(name) as? any BaseStorageFolder
    }

    func createFileAsync(_ desiredName: String, overwrite: Bool = false) async throws -> any BaseStorageFile {
        guard let folder else { throw CocoaError(.featureUnsupported) }
        let file = try await folder.createFileAsync(desiredName, overwrite: overwrite)
        guard let file = file as? MacOSFile else { throw CocoaError(.fileWriteUnknown) }
        return SystemStorageFile(file)
    }

    func createFolderAsync(_ desiredName: String, overwrite: Bool = false) async throws -> any BaseStorageFolder {
        guard let folder else { throw CocoaError(.featureUnsupported) }
        let child = try await folder.createFolderAsync(desiredName, overwrite: overwrite)
        guard let child = child as? MacOSFolder else { throw CocoaError(.fileWriteUnknown) }
        return SystemStorageFolder(child)
    }

    func createItemQueryWithOptions(_ options: QueryOptions) -> BaseStorageItemQueryResult {
        BaseStorageItemQueryResult(folder: self, options: options)
    }

    func createFileQueryWithOptions(_ options: QueryOptions) -> BaseStorageFileQueryResult {
        BaseStorageFileQueryResult(folder: self, options: options)
    }

    func createFolderQueryWithOptions(_ options: QueryOptions) -> BaseStorageFolderQueryResult {
        BaseStorageFolderQueryResult(folder: self, options: options)
    }

    static func getFolderFromPathAsync(_ path: String) async throws -> any BaseStorageFolder {
        try await SystemStorageFolder.fromPathAsync(path)
    }
}
