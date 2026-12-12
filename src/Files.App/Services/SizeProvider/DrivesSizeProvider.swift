// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import FilesStorage
import Foundation

final class DrivesSizeProvider: ISizeProvider {
    let sizeChanged = PassthroughSubject<SizeChangedEventArgs, Never>()
    private var providers: [String: CachedSizeProvider] = [:]
    private var subscriptions: [String: AnyCancellable] = [:]
    private var volumesByPath: [String: String] = [:]

    func cleanAsync() async throws {
        let mounted = Set(try await MacOSDriveManager.mountedVolumeURLs().map(\.path)).union(["/"])
        for volume in providers.keys.filter({ !mounted.contains($0) }) {
            subscriptions.removeValue(forKey: volume)
            if let provider = providers.removeValue(forKey: volume) { await provider.clearAsync() }
        }
        volumesByPath = volumesByPath.filter { mounted.contains($0.value) }
    }

    func clearAsync() async {
        let previous = providers
        providers.removeAll()
        subscriptions.removeAll()
        volumesByPath.removeAll()
        for provider in previous.values { await provider.clearAsync() }
    }

    @discardableResult
    func updateAsync(_ path: String) async throws -> Int64? {
        let volume = try await Self.volumePath(for: path)
        try Task.checkCancellation()
        volumesByPath[path] = volume
        let provider: CachedSizeProvider
        if let existing = providers[volume] {
            provider = existing
        } else {
            provider = CachedSizeProvider()
            providers[volume] = provider
            subscriptions[volume] = provider.sizeChanged.sink { [weak self] in self?.sizeChanged.send($0) }
        }
        return try await provider.updateAsync(path)
    }

    func tryGetSize(_ path: String) -> Int64? {
        guard let volume = volumesByPath[path] else { return nil }
        return providers[volume]?.tryGetSize(path)
    }

    // macOS: drive letters -> the containing mount's URL resource value.
    @concurrent
    private static func volumePath(for path: String) async throws -> String {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { throw CocoaError(.fileReadInvalidFileName) }
        return try URL(fileURLWithPath: path, isDirectory: true).resourceValues(forKeys: [.volumeURLKey]).volume?.path ?? "/"
    }
}
