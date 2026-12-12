// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

public enum FileIdentity {
    // macOS: Win32 file reference numbers -> URL file resource identifiers scoped to their volume.
    public struct Identifier: Equatable {
        fileprivate let volume: NSObject
        fileprivate let file: NSObject
    }

    public static func getFileFRN(_ url: URL) throws -> Identifier? {
        let values = try url.resourceValues(forKeys: [.volumeIdentifierKey, .fileResourceIdentifierKey])
        guard let volume = values.volumeIdentifier as? NSObject,
              let file = values.fileResourceIdentifier as? NSObject else { return nil }
        return Identifier(volume: volume, file: file)
    }
}
