// Copyright (c) Files Community
// Licensed under the MIT License.

public extension IFolder {
    func tryGetFileByNameAsync(_ fileName: String) async throws -> (any IFile)? {
        do { return try await getFirstByNameAsync(fileName) as? any IFile }
        catch is CancellationError { throw CancellationError() }
        catch { return nil }
    }

    func tryGetFolderByNameAsync(_ folderName: String) async throws -> (any IFolder)? {
        do { return try await getFirstByNameAsync(folderName) as? any IFolder }
        catch is CancellationError { throw CancellationError() }
        catch { return nil }
    }
}

public extension IModifiableFolder {
    func tryCreateFileAsync(_ desiredName: String, overwrite: Bool = false) async throws -> (any IFile)? {
        do { return try await createFileAsync(desiredName, overwrite: overwrite) }
        catch is CancellationError { throw CancellationError() }
        catch { return nil }
    }

    func tryCreateFolderAsync(_ desiredName: String, overwrite: Bool = false) async throws -> (any IFolder)? {
        do { return try await createFolderAsync(desiredName, overwrite: overwrite) }
        catch is CancellationError { throw CancellationError() }
        catch { return nil }
    }
}
