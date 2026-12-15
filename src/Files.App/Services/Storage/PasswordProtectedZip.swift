// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import CLibArchive
import Foundation

enum PasswordProtectedZip {
    @concurrent static func extract(_ source: String, to stage: String, password: String, encoding: String?,
                                    progress: Progress) async throws {
        guard !password.utf8.contains(0), let reader = archive_read_new() else { throw CocoaError(.fileReadUnknown) }
        defer { archive_read_free(reader) }
        try check(archive_read_support_format_zip_seekable(reader))
        if let encoding { try check(archive_read_set_format_option(reader, "zip", "hdrcharset", encoding)) }
        try check(archive_read_add_passphrase(reader, password))
        try check(archive_read_open_filename(reader, source, 64 * 1024))

        // libarchive's disk writer temporarily changes the process umask.
        // A canonical path lets O_NOFOLLOW_ANY distinguish system aliases such as /var from archive symlinks.
        guard let resolved = realpath(stage, nil) else { throw fileError() }
        defer { free(resolved) }
        let directory = String(cString: resolved)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory)
        var buffer = Data(count: 64 * 1024)
        var directories: [String: (mode_t, timespec?)] = [:]
        while true {
            try checkCancellation(progress)
            var entry: OpaquePointer?
            let status = archive_read_next_header(reader, &entry)
            if status == ZIP_READER_EOF { break }
            try check(status)
            guard let entry, let name = archive_entry_pathname_utf8(entry) ?? archive_entry_pathname(entry),
                  let path = String(validatingCString: name), !path.isEmpty,
                  archive_entry_hardlink(entry) == nil else { throw CocoaError(.fileReadCorruptFile) }
            // Match bsdtar's handling of leading slashes and refuse parent segments.
            let parts = path.split(separator: "/").filter { $0 != "." }
            guard !parts.contains("..") else { throw CocoaError(.fileReadCorruptFile) }
            guard let name = parts.last else { continue }
            let parent = try extractionDirectory(directory, parts.dropLast(), source: source)
            let target = parent + "/" + name
            let modified = timespec(tv_sec: archive_entry_mtime(entry), tv_nsec: archive_entry_mtime_nsec(entry))

            switch archive_entry_filetype(entry) {
            case S_IFDIR:
                _ = try extractionDirectory(parent, parts.suffix(1), source: source)
                directories[target] = (archive_entry_perm(entry), archive_entry_mtime_is_set(entry) != 0 ? modified : nil)
                continue
            case S_IFLNK:
                guard let link = archive_entry_symlink(entry) else { throw CocoaError(.fileReadCorruptFile) }
                if unlink(target) != 0, errno != ENOENT { throw fileError() }
                guard symlink(link, target) == 0 else { throw fileError() }
            case S_IFREG:
                if unlink(target) != 0, errno != ENOENT { throw fileError() }
                let mode = archive_entry_perm(entry) & 0o777
                let fd = open(target, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW_ANY | O_CLOEXEC, mode | S_IWUSR)
                guard fd >= 0 else { throw fileError() }
                let output = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                var remaining = archive_entry_size(entry)
                while true {
                    try checkCancellation(progress)
                    let count = buffer.withUnsafeMutableBytes { archive_read_data(reader, $0.baseAddress, $0.count) }
                    guard count >= 0, count <= remaining else { throw CocoaError(.fileReadCorruptFile) }
                    if count == 0 { break }
                    try output.write(contentsOf: buffer.prefix(count))
                    remaining -= Int64(count)
                }
                guard remaining == 0 else { throw CocoaError(.fileReadCorruptFile) }
                StorageArchiveService.copyQuarantine(from: source, to: target)
                if mode & S_IWUSR == 0 {
                    var attributes = stat()
                    guard fstat(fd, &attributes) == 0, fchmod(fd, attributes.st_mode & 0o777 & ~S_IWUSR) == 0 else {
                        throw fileError()
                    }
                }
                try output.close()
            default:
                throw CocoaError(.fileReadCorruptFile)
            }
            if archive_entry_mtime_is_set(entry) != 0 { restoreModificationTime(modified, at: target) }
            progress.completedUnitCount += 1
        }
        for (path, metadata) in directories {
            try checkCancellation(progress)
            if let modified = metadata.1 { restoreModificationTime(modified, at: path) }
            var attributes = stat()
            // Keep owner access so staging can still be cleaned up if the final move fails.
            guard lstat(path, &attributes) == 0,
                  chmod(path, (attributes.st_mode & metadata.0 & 0o077) | S_IRWXU) == 0 else { throw fileError() }
        }
    }

    private static func extractionDirectory(_ root: String, _ components: ArraySlice<Substring>,
                                            source: String) throws -> String {
        var path = root
        for component in components {
            path += "/" + component
            // The parent was validated on the previous iteration and staging has no other writers.
            if mkdir(path, 0o777) == 0 {
                StorageArchiveService.copyQuarantine(from: source, to: path)
            } else {
                guard errno == EEXIST else { throw fileError() }
                let fd = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW_ANY | O_CLOEXEC)
                guard fd >= 0 else { throw fileError() }
                close(fd)
            }
        }
        return path
    }

    private static func restoreModificationTime(_ modified: timespec, at path: String) {
        let times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), modified]
        utimensat(AT_FDCWD, path, times, AT_SYMLINK_NOFOLLOW)
    }

    private static func fileError() -> POSIXError {
        POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }

    @concurrent static func create(from root: String, entries: [String], at destination: String, password: String,
                                   compressionLevel: Int, progress: Progress?) async throws {
        try checkCancellation(progress)
        guard !password.utf8.contains(0), let writer = archive_write_new() else { throw CocoaError(.fileWriteUnknown) }
        defer { archive_write_free(writer) }
        guard let disk = archive_read_disk_new() else { throw CocoaError(.fileReadUnknown) }
        defer { archive_read_free(disk) }

        let target = URL(fileURLWithPath: destination)
        let stage = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                appropriateFor: target, create: true)
        defer { try? FileManager.default.removeItem(at: stage) }
        let output = stage.appendingPathComponent(target.lastPathComponent).path

        try check(archive_write_set_format_zip(writer))
        if compressionLevel == 0 {
            try check(archive_write_set_format_option(writer, "zip", "compression", "store"))
        } else {
            try check(archive_write_set_format_option(writer, "zip", "compression-level", String(compressionLevel)))
        }
        try check(archive_write_set_format_option(writer, "zip", "encryption", "aes256"))
        try check(archive_write_set_passphrase(writer, password))
        try check(archive_read_disk_set_symlink_physical(disk))
        try check(archive_write_open_filename(writer, output))
        for name in entries {
            try checkCancellation(progress)
            guard let entry = archive_entry_new() else { throw CocoaError(.fileReadUnknown) }
            defer { archive_entry_free(entry) }
            let source = (root as NSString).appendingPathComponent(name)
            archive_entry_set_pathname(entry, source)
            try check(archive_read_disk_entry_from_file(disk, entry, -1, nil))
            archive_entry_set_pathname(entry, name)
            try check(archive_write_header(writer, entry))
            if archive_entry_filetype(entry) == S_IFREG {
                let fd = open(source, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
                guard fd >= 0 else { throw CocoaError(.fileReadUnknown) }
                let input = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                var attributes = stat()
                guard fstat(fd, &attributes) == 0, attributes.st_mode & S_IFMT == S_IFREG else {
                    throw CocoaError(.fileReadUnknown)
                }
                var remaining = archive_entry_size(entry)
                while remaining > 0 {
                    try checkCancellation(progress)
                    guard let chunk = try input.read(upToCount: Int(min(remaining, 64 * 1024))), !chunk.isEmpty else {
                        throw CocoaError(.fileReadUnknown)
                    }
                    guard chunk.withUnsafeBytes({ archive_write_data(writer, $0.baseAddress, $0.count) }) == chunk.count else {
                        throw CocoaError(.fileWriteUnknown)
                    }
                    remaining -= Int64(chunk.count)
                }
            }
            try check(archive_write_finish_entry(writer))
            progress?.completedUnitCount += 1
        }
        try check(archive_write_close(writer))
        try checkCancellation(progress)
        guard renamex_np(output, destination, UInt32(RENAME_EXCL)) == 0 else {
            throw fileError()
        }
    }

    private static func check(_ status: Int32) throws {
        guard status == ZIP_READER_OK else { throw CocoaError(.fileReadCorruptFile) }
    }

    private static func checkCancellation(_ progress: Progress?) throws {
        try Task.checkCancellation()
        if progress?.isCancelled == true { throw CancellationError() }
    }
}
