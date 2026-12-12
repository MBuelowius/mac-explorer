// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Foundation
import Observation

// macOS: Windows Quick Access and shell item lookups -> ordered filesystem paths owned by the app.
@Observable
final class QuickAccessService: IQuickAccessService {
    static let defaultPinnedFolders: [(key: String, path: String)] = [
        ("Desktop", "Desktop"), ("Documents", "Documents"), ("Downloads", "Downloads"),
        ("Music", "Music"), ("Pictures", "Pictures"), ("Videos", "Movies")
    ].map { ($0.0, FileManager.default.homeDirectoryForCurrentUser.appending(path: $0.1).path) }

    let pinnedFoldersChanged = PassthroughSubject<[String], Never>()
    private(set) var pinnedFolders: [String]
    private let settings: any IGeneralSettingsService
    @ObservationIgnored private var subscription: AnyCancellable?

    init(settings: any IGeneralSettingsService) {
        self.settings = settings
        pinnedFolders = Self.uniquePaths(settings.pinnedFolders)
        subscription = settings.propertyChanged.sink { [weak self] key in
            guard key == "PinnedFolders", let self else { return }
            let paths = Self.uniquePaths(settings.pinnedFolders)
            guard paths != pinnedFolders else { return }
            pinnedFolders = paths
            pinnedFoldersChanged.send(paths)
        }
    }

    func getPinnedFoldersAsync() async -> [String] { pinnedFolders }

    func pinToSidebarAsync(_ folderPaths: [String]) async throws {
        try settings.updatePinnedFolders { $0 = Self.uniquePaths($0 + folderPaths) }
    }

    func unpinFromSidebarAsync(_ folderPaths: [String]) async throws {
        let removed = Set(Self.uniquePaths(folderPaths))
        try settings.updatePinnedFolders { $0 = Self.uniquePaths($0).filter { !removed.contains($0) } }
    }

    func isItemPinned(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.utf8.contains(0) else { return false }
        let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
        return pinnedFolders.contains(normalized)
    }

    func saveAsync(_ items: [String]) async throws {
        try settings.updatePinnedFolders { $0 = Self.uniquePaths(items) }
    }

    private static func uniquePaths(_ paths: [String]) -> [String] {
        var seen = Set<String>()
        return paths.compactMap { path in
            guard path.hasPrefix("/"), !path.utf8.contains(0) else { return nil }
            let normalized = URL(fileURLWithPath: path).standardizedFileURL.path
            return seen.insert(normalized).inserted ? normalized : nil
        }
    }
}
