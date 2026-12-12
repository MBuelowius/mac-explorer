// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage

protocol IBaseStorageFolder: IStorageItem {
    func getItemAsync(_ name: String) async throws -> (any IStorageItem)?
    func getItemsAsync(startIndex: Int, maxItemsToRetrieve: Int) async throws -> [any IStorageItem]
    func createFileAsync(_ desiredName: String, overwrite: Bool) async throws -> any BaseStorageFile
    func createFolderAsync(_ desiredName: String, overwrite: Bool) async throws -> any BaseStorageFolder
}
