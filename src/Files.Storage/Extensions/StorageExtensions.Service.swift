// Copyright (c) Files Community
// Licensed under the MIT License.

public extension IStorageService {
    func tryGetStorableAsync(_ id: String) async throws -> (any IStorable)? {
        if let folder = try await tryGetFolderAsync(id) { return folder }
        return try await tryGetFileAsync(id)
    }

    func tryGetFolderAsync(_ id: String) async throws -> (any IFolder)? {
        do { return try await getFolderAsync(id) }
        catch is CancellationError { throw CancellationError() }
        catch { return nil }
    }

    func tryGetFileAsync(_ id: String) async throws -> (any IFile)? {
        do { return try await getFileAsync(id) }
        catch is CancellationError { throw CancellationError() }
        catch { return nil }
    }
}
