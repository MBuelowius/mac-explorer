// Copyright (c) Files Community
// Licensed under the MIT License.

public protocol IStorageService: Sendable {
    func getFileAsync(_ id: String) async throws -> any IFile
    func getFolderAsync(_ id: String) async throws -> any IFolder
}
