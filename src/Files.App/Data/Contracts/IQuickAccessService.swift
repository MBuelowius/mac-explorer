// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
protocol IQuickAccessService: AnyObject, Sendable {
    var pinnedFolders: [String] { get }
    var pinnedFoldersChanged: PassthroughSubject<[String], Never> { get }
    func getPinnedFoldersAsync() async -> [String]
    func pinToSidebarAsync(_ folderPaths: [String]) async throws
    func unpinFromSidebarAsync(_ folderPaths: [String]) async throws
    func isItemPinned(_ path: String) -> Bool
    func saveAsync(_ items: [String]) async throws
}

extension IQuickAccessService {
    func pinToSidebarAsync(_ path: String) async throws { try await pinToSidebarAsync([path]) }
    func unpinFromSidebarAsync(_ path: String) async throws { try await unpinFromSidebarAsync([path]) }
}
