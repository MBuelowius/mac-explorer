// Copyright (c) Files Community
// Licensed under the MIT License.

public enum StorableType: Sendable {
    case all, file, folder
}

public protocol IFolder: IStorable {
    func getItemsAsync(_ type: StorableType) -> AsyncThrowingStream<any IStorableChild, Error>
    func getFirstByNameAsync(_ name: String) async throws -> (any IStorableChild)?
}

public extension IFolder {
    func getItemsAsync() -> AsyncThrowingStream<any IStorableChild, Error> {
        getItemsAsync(.all)
    }

    func getFirstByNameAsync(_ name: String) async throws -> (any IStorableChild)? {
        try await getItemsAsync().first { $0.name == name }
    }
}

public protocol IChildFolder: IFolder, IStorableChild {}

public protocol IModifiableFolder: IFolder {
    func createFileAsync(_ desiredName: String, overwrite: Bool) async throws -> any IFile
    func createFolderAsync(_ desiredName: String, overwrite: Bool) async throws -> any IFolder
}
