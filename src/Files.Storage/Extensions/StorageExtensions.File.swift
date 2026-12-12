// Copyright (c) Files Community
// Licensed under the MIT License.

import Darwin
import Foundation

public extension IFile {
    func tryOpenStreamAsync(_ access: FileAccess) async throws -> FileHandle? {
        do { return try await openStreamAsync(access) }
        catch is CancellationError { throw CancellationError() }
        catch { return nil }
    }

    // macOS: .NET streams and FileShare options -> Foundation FileHandle and POSIX sharing semantics.
    @concurrent
    func copyContentsToAsync(_ destination: any IFile) async throws {
        guard id != destination.id else { return }
        let source = try await openStreamAsync(.read)
        defer { try? source.close() }
        let target = try await destination.openStreamAsync(.write)
        defer { try? target.close() }
        var sourceInfo = stat()
        var targetInfo = stat()
        guard fstat(source.fileDescriptor, &sourceInfo) == 0,
              fstat(target.fileDescriptor, &targetInfo) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        guard sourceInfo.st_dev != targetInfo.st_dev || sourceInfo.st_ino != targetInfo.st_ino else { return }
        try Task.checkCancellation()
        try target.truncate(atOffset: 0)
        while let data = try source.read(upToCount: 64 * 1024), !data.isEmpty {
            try Task.checkCancellation()
            try target.write(contentsOf: data)
        }
    }
}
