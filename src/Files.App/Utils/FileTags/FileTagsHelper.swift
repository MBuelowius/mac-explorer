// Copyright (c) Files Community
// Licensed under the MIT License.

import Darwin
import Foundation

enum FileTagsHelper {
    // macOS: NTFS :files alternate stream of tag UIDs -> Finder's tag attribute, a binary plist of "Name\n<label index>"
    // entries. URL tagNames writes label 0 for custom names, so the raw attribute is written to keep each tag's colour.
    private static let attribute = "com.apple.metadata:_kMDItemUserTags"

    // Finder label colours 1...7 (Gray, Green, Purple, Blue, Yellow, Red, Orange), as NSWorkspace.fileLabelColors reports them.
    static let finderLabelColors: [UInt32] = [0xB6B6B6, 0xBED954, 0xCAA0DE, 0x67B2FE, 0xF1DD54, 0xFD796B, 0xF8B651]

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
        guard let tags = try PropertyListSerialization.propertyList(from: bytes.prefix(count), format: nil) as? [String] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return tags
    }

    static func writeFileTag(_ path: String, _ tags: [String]) throws {
        guard path.hasPrefix("/"), !path.utf8.contains(0), tags.allSatisfy({ !name($0).isEmpty }) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        if tags.isEmpty {
            let result = removexattr(path, attribute, XATTR_NOFOLLOW)
            guard result == 0 || errno == ENOATTR else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        } else {
            let bytes = try PropertyListSerialization.data(fromPropertyList: tags, format: .binary, options: 0)
            let result = bytes.withUnsafeBytes { data in
                setxattr(path, attribute, data.baseAddress, data.count, 0, XATTR_NOFOLLOW)
            }
            guard result == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        }
    }

    static func name(_ tag: String) -> String {
        String(tag.prefix { $0 != "\n" })
    }

    static func isSameTag(_ tag: String, _ name: String) -> Bool {
        self.name(tag).caseInsensitiveCompare(name) == .orderedSame
    }

    // macOS: a tag definition's free hex colour -> the nearest Finder label, since Finder tags only carry a label index.
    static func finderLabel(forColor color: String) -> Int {
        let digits = color.drop { $0 == "#" }
        guard digits.count == 6 || digits.count == 8, let value = UInt32(digits.suffix(6), radix: 16) else { return 0 }
        if digits.count == 8, digits.prefix(2) == "00" { return 0 }
        func channels(_ rgb: UInt32) -> [Int] { [Int(rgb >> 16 & 0xFF), Int(rgb >> 8 & 0xFF), Int(rgb & 0xFF)] }
        let target = channels(value)
        let distances = finderLabelColors.map { zip(channels($0), target).reduce(0) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) } }
        return distances.indices.min { distances[$0] < distances[$1] }.map { $0 + 1 } ?? 0
    }

    static func color(forFinderLabel label: Int) -> String {
        guard (1...finderLabelColors.count).contains(label) else { return "#00000000" }
        return String(format: "#FF%06X", finderLabelColors[label - 1])
    }

    static func finderTag(_ tag: TagViewModel) -> String {
        "\(tag.name ?? "")\n\(finderLabel(forColor: tag.color))"
    }

    // The entry named oldName becomes newTag in place, or goes when newTag is nil; a second entry with the new name goes.
    static func retagged(_ tags: [String], from oldName: String, to newTag: String?) -> [String] {
        guard let index = tags.firstIndex(where: { isSameTag($0, oldName) }) else { return tags }
        let newName = newTag.map(name)
        return tags.indices.compactMap { offset in
            if offset == index { return newTag }
            let tag = tags[offset]
            return isSameTag(tag, oldName) || newName.map { isSameTag(tag, $0) } == true ? nil : tag
        }
    }

    // The label index on the file takes precedence over a saved definition's color.
    static func tagViewModels(_ tags: [String], definitions: [TagViewModel]) -> [TagViewModel] {
        tags.map { tag in
            let name = self.name(tag)
            let definition = definitions.first { $0.name.map { isSameTag(tag, $0) } == true }
            let label = Int(tag.drop { $0 != "\n" }.dropFirst()) ?? 0
            return TagViewModel(name: name, color: color(forFinderLabel: label), uid: definition?.uid ?? name)
        }
    }
}
