// Copyright (c) Files Community
// Licensed under the MIT License.

import Darwin
import Foundation

enum FileTagsHelper {
    // macOS: NTFS :files alternate stream -> a Files-owned extended attribute containing the same comma-separated UIDs.
    private static let attribute = "org.filescommunity.Files.tags"

    static func readFileTag(_ path: String) throws -> [String] {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw CocoaError(.fileReadInvalidFileName) }
        let length = getxattr(path, attribute, nil, 0, 0, XATTR_NOFOLLOW)
        if length == -1 && errno == ENOATTR { return [] }
        guard length >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        if length == 0 { return [] }

        var bytes = Data(count: length)
        let count = bytes.withUnsafeMutableBytes { data in
            getxattr(path, attribute, data.baseAddress, data.count, 0, XATTR_NOFOLLOW)
        }
        guard count >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        guard let value = String(bytes: bytes.prefix(count), encoding: .utf8) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return value.split(separator: ",").map(String.init)
    }

    static func writeFileTag(_ path: String, _ tags: [String]) throws {
        guard path.hasPrefix("/"), !path.utf8.contains(0),
              tags.allSatisfy({ !$0.isEmpty && !$0.contains(",") && !$0.utf8.contains(0) }) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        if tags.isEmpty {
            let result = removexattr(path, attribute, XATTR_NOFOLLOW)
            guard result == 0 || errno == ENOATTR else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        } else {
            let bytes = Data(tags.joined(separator: ",").utf8)
            let result = bytes.withUnsafeBytes { data in
                setxattr(path, attribute, data.baseAddress, data.count, 0, XATTR_NOFOLLOW)
            }
            guard result == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        }
    }
}
