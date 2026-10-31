import Foundation
import Darwin

public struct FileTag: Codable, Hashable, Sendable {
    public let name: String
    public let color: Int
    public init(_ name: String, color: Int = 0) { self.name = name; self.color = color }
    public static let standard: [FileTag] = [FileTag("Red", color: 6), FileTag("Orange", color: 7), FileTag("Yellow", color: 5), FileTag("Green", color: 2), FileTag("Blue", color: 4), FileTag("Purple", color: 3), FileTag("Gray", color: 1)]
}

public enum FileTags {
    static let attribute = "com.apple.metadata:_kMDItemUserTags"
    public static func read(_ url: URL) throws -> [FileTag] {
        let count = getxattr(url.path, attribute, nil, 0, 0, XATTR_NOFOLLOW)
        if count < 0 {
            if errno == ENOATTR || errno == ENOTSUP { return [] }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        var data = Data(count: count)
        let result = data.withUnsafeMutableBytes { getxattr(url.path, attribute, $0.baseAddress, count, 0, XATTR_NOFOLLOW) }
        guard result >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        data.count = result
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> [FileTag] {
        guard let names = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String] else { throw CocoaError(.propertyListReadCorrupt) }
        return names.map { value in
            let parts = value.split(separator: "\n", omittingEmptySubsequences: false)
            return FileTag(String(parts[0]), color: parts.count > 1 ? Int(parts.last!) ?? 0 : 0)
        }
    }
    public static func write(_ tags: [FileTag], to url: URL) throws {
        let data = try encode(tags)
        let result = data.withUnsafeBytes { setxattr(url.path, attribute, $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) }
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    static func encode(_ tags: [FileTag]) throws -> Data {
        var unique: [FileTag] = []
        for tag in tags {
            let name = tag.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, !name.contains("\n"), !name.contains("\0"), (0...7).contains(tag.color) else { throw ExplorerError.invalidName }
            if !unique.contains(where: { $0.name == name }) { unique.append(FileTag(name, color: tag.color)) }
        }
        return try PropertyListSerialization.data(fromPropertyList: unique.map { "\($0.name)\n\($0.color)" }, format: .binary, options: 0)
    }
}
