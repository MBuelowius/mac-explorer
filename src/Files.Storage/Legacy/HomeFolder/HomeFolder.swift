// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

public struct HomeFolder: IHomeFolder {
    public let id = "Home"
    public let name = "Home"

    private let pinnedPaths: @Sendable () async -> [String]

    public init(pinnedPaths: @escaping @Sendable () async -> [String]) {
        self.pinnedPaths = pinnedPaths
    }

    public func getItemsAsync(_ type: StorableType) -> AsyncThrowingStream<any IStorableChild, Error> {
        guard type != .file else { return AsyncThrowingStream { $0.finish() } }
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await yieldFolders(paths: pinnedPaths(), into: continuation)
                    try await yieldFolders(paths: Self.mountedPaths(network: false), into: continuation)
                    try await yieldFolders(paths: Self.mountedPaths(network: true), into: continuation)
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // macOS: the Quick Access and NetHood shell namespaces -> app-owned pins and mounted network volumes.
    public func getQuickAccessFolderAsync() -> AsyncThrowingStream<any IStorableChild, Error> {
        folders(for: pinnedPaths)
    }

    public func getLogicalDrivesAsync() -> AsyncThrowingStream<any IStorableChild, Error> {
        folders { try await Self.mountedPaths(network: false) }
    }

    public func getNetworkLocationsAsync() -> AsyncThrowingStream<any IStorableChild, Error> {
        folders { try await Self.mountedPaths(network: true) }
    }

    @concurrent
    private static func mountedPaths(network: Bool) async throws -> [String] {
        try await MacOSDriveManager.mountedVolumeURLs(network: network).map(\.path)
    }

    private func folders(
        for paths: @escaping @Sendable () async throws -> [String]
    ) -> AsyncThrowingStream<any IStorableChild, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    try await yieldFolders(paths: paths(), into: continuation)
                    continuation.finish()
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func yieldFolders(
        paths: [String], into continuation: AsyncThrowingStream<any IStorableChild, Error>.Continuation
    ) async throws {
        for path in paths {
            try Task.checkCancellation()
            if let folder = try await MacOSStorable.tryParse(URL(fileURLWithPath: path, isDirectory: true)) as? MacOSFolder {
                if case .terminated = continuation.yield(folder) { return }
            }
        }
    }
}
