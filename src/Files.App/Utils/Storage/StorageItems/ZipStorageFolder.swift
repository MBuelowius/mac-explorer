// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import CLibArchive
import Foundation

struct ZipStorageFolder: Codable, Equatable, Sendable {
    struct Entry: Sendable {
        let path: String
        let isDirectory: Bool
        let isEncrypted: Bool
        let size: Int64
        let modified: Date?

        var name: String { String(path.split(separator: "/").last ?? "") }
        var isZip: Bool { !isDirectory && !isEncrypted && ZipStorageFolder.hasZipExtension(name) }
    }

    struct MaterializedFile: Sendable {
        let url: URL

        func discard() {
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
    }

    let container: String
    let components: [String]

    static func hasZipExtension(_ path: String) -> Bool {
        (path as NSString).pathExtension.lowercased() == "zip"
    }

    // The first real ZIP file is the only filesystem path in an archive location.
    init?(path: String) {
        guard path.hasPrefix("/") else { return nil }
        var candidate = path
        var entries: [String] = []
        while candidate != "/" {
            if Self.hasZipExtension(candidate),
               (try? URL(fileURLWithPath: candidate).resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                container = candidate
                components = entries.reversed()
                return
            }
            entries.append((candidate as NSString).lastPathComponent)
            let parent = (candidate as NSString).deletingLastPathComponent
            guard !parent.isEmpty, parent != candidate else { return nil }
            candidate = parent
        }
        return nil
    }

    func child(_ name: String) -> Self {
        Self(container: container, components: components + [name])
    }

    private init(container: String, components: [String]) {
        self.container = container
        self.components = components
    }

    @concurrent func list() async throws -> [Entry] {
        try resolve { _, path, entries in
            guard path.isEmpty || entries[path]?.isDirectory == true else { throw CocoaError(.fileNoSuchFile) }
            return entries.values.filter { ($0.path as NSString).deletingLastPathComponent == path }
        }
    }

    @concurrent func materialize() async throws -> MaterializedFile {
        try resolve(enterFinalZip: false) { archive, path, entries in
            guard let entry = entries[path], !entry.isDirectory, !entry.isEncrypted else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
            return try extract(entry, from: archive)
        }
    }

    private func resolve<Result>(
        enterFinalZip: Bool = true, _ visit: (String, String, [String: Entry]) throws -> Result
    ) throws -> Result {
        var archive = container
        var extracted: MaterializedFile?
        defer { extracted?.discard() }
        var entries = try Self.catalog(archive)
        var path = ""
        for (index, component) in components.enumerated() {
            path = path.isEmpty ? component : path + "/" + component
            guard let entry = entries[path] else { throw CocoaError(.fileNoSuchFile) }
            if entry.isZip, enterFinalZip || index < components.count - 1 {
                let next = try extract(entry, from: archive)
                extracted?.discard()
                extracted = next
                archive = next.url.path
                entries = try Self.catalog(archive)
                path = ""
            }
        }
        return try visit(archive, path, entries)
    }

    private static func catalog(_ archive: String) throws -> [String: Entry] {
        var entries: [String: Entry] = [:]
        var seen: Set<String> = []
        var blocked: Set<String> = []
        try read(archive) { _, header, path in
            let type = Int32(archive_entry_filetype(header))
            guard seen.insert(path).inserted, archive_entry_hardlink(header) == nil,
                  type == S_IFREG || type == S_IFDIR else {
                blocked.insert(path)
                return
            }
            entries[path] = Entry(
                path: path, isDirectory: type == S_IFDIR, isEncrypted: archive_entry_is_encrypted(header) != 0,
                size: archive_entry_size(header), modified: archive_entry_mtime_is_set(header) == 0 ? nil
                    : Date(timeIntervalSince1970: Double(archive_entry_mtime(header)))
            )
        }
        for entry in Array(entries.values) {
            var parent = (entry.path as NSString).deletingLastPathComponent
            while !parent.isEmpty, entries[parent] == nil, !blocked.contains(parent) {
                entries[parent] = Entry(path: parent, isDirectory: true, isEncrypted: false, size: 0, modified: nil)
                parent = (parent as NSString).deletingLastPathComponent
            }
        }
        return entries.filter { path, _ in
            var ancestor = path
            while !ancestor.isEmpty {
                if blocked.contains(ancestor) || (ancestor != path && entries[ancestor]?.isDirectory == false) { return false }
                ancestor = (ancestor as NSString).deletingLastPathComponent
            }
            return true
        }
    }

    private func extract(_ entry: Entry, from archive: String) throws -> MaterializedFile {
        // Only the leaf name is used. Archive paths and metadata never reach filesystem extraction APIs.
        var template = FileManager.default.temporaryDirectory.appendingPathComponent("Refiles-ZIP.XXXXXX").path.utf8CString
        guard let directory = template.withUnsafeMutableBufferPointer({ buffer in
            mkdtemp(buffer.baseAddress).map { String(cString: $0) }
        }) else { throw CocoaError(.fileWriteUnknown) }
        let url = URL(fileURLWithPath: directory, isDirectory: true).appendingPathComponent(entry.name, isDirectory: false)
        let result = MaterializedFile(url: url)
        var succeeded = false
        defer { if !succeeded { result.discard() } }
        let fd = open(url.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw CocoaError(.fileWriteUnknown) }
        let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        var found = false
        try Self.read(archive) { reader, header, path in
            guard path == entry.path else { return }
            guard !found, Int32(archive_entry_filetype(header)) == S_IFREG, archive_entry_hardlink(header) == nil,
                  archive_entry_is_encrypted(header) == 0, archive_entry_size(header) == entry.size else {
                throw CocoaError(.fileReadCorruptFile)
            }
            found = true
            var buffer = Data(count: 64 * 1024)
            var remaining = entry.size
            while true {
                try Task.checkCancellation()
                let count = buffer.withUnsafeMutableBytes { archive_read_data(reader, $0.baseAddress, $0.count) }
                guard count >= 0, count <= remaining else { throw CocoaError(.fileReadCorruptFile) }
                if count == 0 { break }
                try output.write(contentsOf: buffer.prefix(count))
                remaining -= Int64(count)
            }
            guard remaining == 0 else { throw CocoaError(.fileReadCorruptFile) }
        }
        guard found else { throw CocoaError(.fileNoSuchFile) }
        StorageArchiveService.copyQuarantine(from: container, to: url.path)
        guard fchmod(fd, 0o400) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        try output.close()
        succeeded = true
        return result
    }

    private static func read(
        _ path: String, _ visit: (OpaquePointer, OpaquePointer, String) throws -> Void
    ) throws {
        let fd = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              let reader = archive_read_new() else { throw CocoaError(.fileReadUnknown) }
        defer { archive_read_free(reader) }
        guard archive_read_support_format_zip_seekable(reader) == ZIP_READER_OK else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let opened = archive_read_open_fd(reader, fd, 64 * 1024)
        if opened != ZIP_READER_OK {
            if isEmptyZip(fd, size: info.st_size) { return }
            throw CocoaError(.fileReadCorruptFile)
        }

        var header: OpaquePointer?
        while true {
            try Task.checkCancellation()
            let status = archive_read_next_header(reader, &header)
            if status == ZIP_READER_EOF { return }
            guard status == ZIP_READER_OK, let header else { throw CocoaError(.fileReadCorruptFile) }
            guard let name = archive_entry_pathname_utf8(header) ?? archive_entry_pathname(header),
                  let path = String(validatingCString: name), let safePath = entryPath(path) else { continue }
            try visit(reader, header, safePath)
        }
    }

    // The seekable reader needs a central directory to identify a ZIP. An empty ZIP
    // has only the end record and an optional comment.
    private static func isEmptyZip(_ fd: Int32, size: off_t) -> Bool {
        guard (22...65_557).contains(size) else { return false }
        var record = [UInt8](repeating: 0, count: 22)
        guard pread(fd, &record, record.count, 0) == record.count,
              record.prefix(4).elementsEqual([0x50, 0x4B, 0x05, 0x06]),
              record[4..<20].allSatisfy({ $0 == 0 }) else { return false }
        let commentLength = Int(record[20]) | Int(record[21]) << 8
        return size == 22 + commentLength
    }

    private static func entryPath(_ path: String) -> String? {
        guard !path.hasPrefix("/"), !path.contains("\\"), !path.contains(":") else { return nil }
        let parts = path.split(separator: "/")
        guard !parts.contains("..") else { return nil }
        let relative = parts.filter { $0 != "." }.joined(separator: "/")
        return relative.isEmpty ? nil : relative
    }
}
