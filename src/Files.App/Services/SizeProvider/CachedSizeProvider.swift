// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Foundation

final class CachedSizeProvider: ISizeProvider {
    let sizeChanged = PassthroughSubject<SizeChangedEventArgs, Never>()
    private var sizes: [String: Int64] = [:]
    private var generation = 0

    func cleanAsync() async {}

    func clearAsync() async {
        generation += 1
        sizes.removeAll()
    }

    func tryGetSize(_ path: String) -> Int64? { sizes[path] }

    @discardableResult
    func updateAsync(_ path: String) async throws -> Int64? {
        try Task.checkCancellation()
        guard path.hasPrefix("/"), !path.utf8.contains(0) else {
            throw CocoaError(.fileReadInvalidFileName)
        }
        let request = generation
        if sizes[path] == nil { sizeChanged.send(.init(path: path)) }
        let size = try await Self.sizeOfDirectory(at: URL(fileURLWithPath: path, isDirectory: true)) { [weak self] size in
            await self?.reportProgress(path, size: size, generation: request)
        }
        try Task.checkCancellation()
        guard generation == request else { return nil }
        sizes[path] = size
        sizeChanged.send(.init(path: path, newSize: size, valueState: .final))
        return size
    }

    private func reportProgress(_ path: String, size: Int64, generation: Int) {
        guard self.generation == generation else { return }
        sizeChanged.send(.init(path: path, newSize: size, valueState: .intermediate))
    }

    // macOS: Win32 FindFirstFileEx recursion -> cancellable FileManager enumeration and URL metadata.
    @concurrent
    static func sizeOfDirectory(
        at directory: URL, excludingNames: Set<String> = [],
        onProgress: (@Sendable (Int64) async -> Void)? = nil
    ) async throws -> Int64 {
        try Task.checkCancellation()
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        var error: (any Error)?
        guard let entries = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: Array(keys), errorHandler: { _, failure in
                error = failure
                return false
            }
        ) else { throw CocoaError(.fileReadUnknown, userInfo: [NSURLErrorKey: directory]) }

        let clock = ContinuousClock()
        var lastUpdate = clock.now
        var size: Int64 = 0
        while let url = entries.nextObject() as? URL {
            try Task.checkCancellation()
            if !excludingNames.isEmpty, excludingNames.contains(url.lastPathComponent),
               url.deletingLastPathComponent().path == directory.path {
                entries.skipDescendants()
                continue
            }
            do {
                let values = try url.resourceValues(forKeys: keys)
                if values.isSymbolicLink == true {
                    entries.skipDescendants()
                } else if values.isRegularFile == true {
                    size += Int64(values.fileSize ?? 0)
                }
            } catch let failure as CocoaError where [.fileNoSuchFile, .fileReadNoSuchFile].contains(failure.code) {
                continue
            }
            if let onProgress, lastUpdate.duration(to: clock.now) >= .milliseconds(500) {
                lastUpdate = clock.now
                await onProgress(size)
            }
        }
        try Task.checkCancellation()
        if let error { throw error }
        return size
    }
}
