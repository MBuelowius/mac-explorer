// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

// macOS: OwlCore SystemFile and SystemFolder adapters -> Foundation-backed MacOSFile and MacOSFolder.
public struct MacOSStorageService: IStorageService {
    public init() {}

    @concurrent
    public func getFileAsync(_ id: String) async throws -> any IFile {
        try Task.checkCancellation()
        guard id.hasPrefix("/"), !id.utf8.contains(0) else { throw CocoaError(.fileReadInvalidFileName) }
        let url = URL(fileURLWithPath: id)
        guard let file = try MacOSStorable.parse(url) as? MacOSFile else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: url])
        }
        return file
    }

    @concurrent
    public func getFolderAsync(_ id: String) async throws -> any IFolder {
        try Task.checkCancellation()
        guard id.hasPrefix("/"), !id.utf8.contains(0) else { throw CocoaError(.fileReadInvalidFileName) }
        let url = URL(fileURLWithPath: id)
        guard let folder = try MacOSStorable.parse(url) as? MacOSFolder else {
            throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: url])
        }
        return folder
    }
}
