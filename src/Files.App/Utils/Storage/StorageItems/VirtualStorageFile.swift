// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage
import Foundation

struct VirtualStorageFile: BaseStorageFile {
    let contents: Data
    let name: String
    var file: MacOSFile? { nil }

    var basicProperties: BaseBasicProperties {
        BaseBasicProperties(size: Int64(contents.count), dateCreated: nil, dateModified: nil, dateAccessed: nil)
    }

    // macOS: WinRT streamed files -> a new Foundation input stream per read of the virtual contents.
    func openReadAsync() async throws -> StreamWithContentType {
        try Task.checkCancellation()
        return StreamWithContentType(stream: InputStream(data: contents), contentType: contentType)
    }

    func readDataAsync(maxLength: Int?) async throws -> Data {
        try Task.checkCancellation()
        guard let maxLength else { return contents }
        return Data(contents.prefix(max(0, maxLength)))
    }
}
