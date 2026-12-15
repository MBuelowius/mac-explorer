// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

// macOS: SevenZipSharp's ArchiveFileInfo -> one entry of a `bsdtar -t -v` listing.
struct ArchiveFileInfo: Sendable, Equatable {
    var fileName: String
    var isDirectory: Bool
    var size: Int64
    var lastWriteTime: Date?
}

enum ArchiveEntryHelpers {
    // A single compressed stream (.gz, .bz2, .xz) has one entry and no stored name.
    private static let namelessEntryPlaceholder = "[no name]"

    static func getArchiveFileData(_ entries: [ArchiveFileInfo], _ containerPath: String) -> [ArchiveFileInfo] {
        entries.map { entry in
            var entry = entry
            entry.fileName = getEntryName(entry, containerPath)
            return entry
        }.filter { !hasParentSegment($0.fileName) }
    }

    // An entry with a ".." segment points outside the archive, so it is not listed.
    static func hasParentSegment(_ entryName: String) -> Bool {
        entryName.split(whereSeparator: { $0 == "/" || $0 == "\\" }).contains("..")
    }

    static func getEntryName(_ entry: ArchiveFileInfo, _ containerPath: String) -> String {
        if !entry.fileName.isEmpty, entry.fileName != namelessEntryPlaceholder { return entry.fileName }
        let fallback = ((containerPath as NSString).lastPathComponent as NSString).deletingPathExtension
        return fallback.isEmpty ? namelessEntryPlaceholder : fallback
    }

    // Parses `bsdtar -t -v` output in the C locale: "drwxr-xr-x  0 501 0  0 Dec 15 15:59 ./d/". Entries older than
    // six months show the year in place of the time; names escape bytes outside ASCII as \ooo and "\" as "\\".
    static func parseListing(_ text: String, now: Date = .now) -> [ArchiveFileInfo] {
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        let calendar = Calendar(identifier: .gregorian)
        return text.split(separator: "\n").compactMap { line in
            guard let match = line.wholeMatch(of: /(\S)\S*\s+\d+\s+\S+\s+\S+\s+(\d+)\s+(\w{3})\s+(\d+)\s+(\d+):?(\d*) (.*)/),
                  let month = months.firstIndex(of: String(match.3)) else { return nil }
            var name = Substring(match.7)
            if let link = name.range(of: match.1 == "l" ? " -> " : " link to "), match.1 == "l" || match.1 == "h" {
                name = name[..<link.lowerBound]
            }
            var fileName = unescape(name)
            if fileName.hasPrefix("./") { fileName.removeFirst(2) }
            let isDirectory = match.1 == "d" || fileName.hasSuffix("/")
            while fileName.hasSuffix("/") { fileName.removeLast() }
            guard !fileName.isEmpty, fileName != "." else { return nil }
            var date = DateComponents(month: month + 1, day: Int(match.4))
            if match.6.isEmpty {
                date.year = Int(match.5)
            } else {
                date.year = calendar.component(.year, from: now)
                date.hour = Int(match.5)
                date.minute = Int(match.6)
            }
            var lastWriteTime = calendar.date(from: date)
            if !match.6.isEmpty, let time = lastWriteTime, time > now.addingTimeInterval(86_400) {
                lastWriteTime = calendar.date(byAdding: .year, value: -1, to: time)
            }
            return ArchiveFileInfo(fileName: fileName, isDirectory: isDirectory, size: Int64(match.2) ?? 0,
                                   lastWriteTime: lastWriteTime)
        }
    }

    private static func unescape(_ name: Substring) -> String {
        let escapes: [UInt8: UInt8] = [0x61: 0x07, 0x62: 0x08, 0x66: 0x0C, 0x6E: 0x0A, 0x72: 0x0D, 0x74: 0x09, 0x76: 0x0B, 0x5C: 0x5C]
        let utf8 = Array(name.utf8)
        var bytes: [UInt8] = []
        var index = 0
        while index < utf8.count {
            if utf8[index] == 0x5C, index + 3 < utf8.count,
               let value = UInt8(String(decoding: utf8[(index + 1)...(index + 3)], as: UTF8.self), radix: 8) {
                bytes.append(value)
                index += 4
            } else if utf8[index] == 0x5C, index + 1 < utf8.count, let value = escapes[utf8[index + 1]] {
                bytes.append(value)
                index += 2
            } else {
                bytes.append(utf8[index])
                index += 1
            }
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    // Reads the zip central directory: each entry's general purpose flags and raw name bytes. Nil for zip64 or
    // anything that is not a zip.
    static func zipCentralDirectory(_ path: String) -> [(flags: UInt16, name: Data)]? {
        guard let handle = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), size >= 22 else { return nil }
        let tailLength = min(size, 65_557)
        try? handle.seek(toOffset: size - tailLength)
        guard let tail = try? handle.read(upToCount: Int(tailLength)), tail.count >= 22 else { return nil }
        let bytes = [UInt8](tail)
        func u16(_ data: [UInt8], _ at: Int) -> Int { Int(data[at]) | Int(data[at + 1]) << 8 }
        func u32(_ data: [UInt8], _ at: Int) -> Int { u16(data, at) | u16(data, at + 2) << 16 }
        guard let end = stride(from: bytes.count - 22, through: 0, by: -1).first(where: { u32(bytes, $0) == 0x0605_4b50 }) else { return nil }
        let count = u16(bytes, end + 10), length = u32(bytes, end + 12), offset = u32(bytes, end + 16)
        guard offset != 0xFFFF_FFFF, UInt64(offset + length) <= size else { return nil }
        try? handle.seek(toOffset: UInt64(offset))
        guard let directory = try? handle.read(upToCount: length).map({ [UInt8]($0) }) else { return nil }
        var entries: [(UInt16, Data)] = []
        var at = 0
        for _ in 0..<count {
            guard at + 46 <= directory.count, u32(directory, at) == 0x0201_4b50 else { return nil }
            let nameLength = u16(directory, at + 28)
            guard at + 46 + nameLength <= directory.count else { return nil }
            entries.append((UInt16(u16(directory, at + 8)), Data(directory[(at + 46)..<(at + 46 + nameLength)])))
            at += 46 + nameLength + u16(directory, at + 30) + u16(directory, at + 32)
        }
        return entries
    }
}
