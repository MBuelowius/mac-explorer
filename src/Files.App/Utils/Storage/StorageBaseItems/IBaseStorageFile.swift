// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage
import Foundation

protocol IBaseStorageFile: IStorageItem {
    var contentType: String { get }
    var fileType: String { get }
    func openAsync(_ accessMode: FileAccess) async throws -> FileHandle
    func openReadAsync() async throws -> StreamWithContentType
    func readDataAsync(maxLength: Int?) async throws -> Data
    func writeBytesAsync(_ bytes: Data) async throws
}
