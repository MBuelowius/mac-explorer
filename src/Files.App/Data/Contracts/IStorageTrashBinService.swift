// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine
import FilesStorage
import Foundation

@MainActor
protocol IStorageTrashBinService: AnyObject {
    var watcher: any ITrashWatcher { get }
    var stateChanged: PassthroughSubject<Void, Never> { get }
    var trashURL: URL { get }
    func startWatching() throws
    func getAllRecycleBinFoldersAsync() async throws -> [URL]
    func queryRecycleBinAsync() async throws -> (hasRecycleBin: Bool, numItems: Int, binSize: Int64)
    func getSizeAsync() async throws -> Int64
    func hasItems() -> Bool
    func isUnderTrashBin(_ path: String?) -> Bool
    func canGoTrashBin(_ path: String?) async -> Bool
    func trashItemAsync(at url: URL) async throws -> URL
    func originalPath(for url: URL) -> String?
    func dateDeleted(for url: URL) -> Date?
    func emptyTrashBin() async throws
    func restoreTrashAsync(at url: URL) async throws
    func restoreAllTrashesAsync() async throws -> (restored: Int, skipped: Int)
}
