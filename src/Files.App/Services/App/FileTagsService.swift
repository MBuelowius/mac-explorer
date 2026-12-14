// Copyright (c) Files Community
// Licensed under the MIT License.

import CoreServices
import FilesShared
import FilesStorage
import Foundation

// macOS: a file's tags are its Finder tags, so the app shares them with Finder and there is no separate tag index.
final class FileTagsService: IFileTagsService {
    private let settings: any IFileTagsSettingsService
    private let storage: any IStorageService
    private let trash: any IStorageTrashBinService

    init(settings: any IFileTagsSettingsService, storage: any IStorageService, trash: any IStorageTrashBinService) {
        self.settings = settings
        self.storage = storage
        self.trash = trash
    }

    func isSupportedAsync() async -> Bool { true }

    // macOS: tag UIDs -> Finder tag entries ("Name\n<label index>"), as ListedItem.fileTags holds them.
    func setFileTagAsync(_ storable: any IStorable, _ tagUids: [String]) async throws {
        try Task.checkCancellation()
        var seen = Set<String>()
        let tags = tagUids.filter { seen.insert(FileTagsHelper.name($0).lowercased()).inserted }
        try FileTagsHelper.writeFileTag(URL(fileURLWithPath: storable.id).standardizedFileURL.path, tags)
    }

    func getTagsAsync() async -> [TagViewModel] { settings.fileTagList }

    // A tag UID from settings resolves to its name; any other value is taken as a Finder tag name.
    func getItemsForTagAsync(_ tagUid: String) async throws -> [TaggedItemModel] {
        let name = settings.fileTagList.first { $0.uid == tagUid }?.name ?? tagUid
        let literal = name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "*", with: "\\*")
        return try await taggedItems("kMDItemUserTags == \"\(literal)\"c")
    }

    func getAllFileTagsAsync() async throws -> [TaggedItemModel] {
        try await taggedItems("kMDItemUserTags == \"*\"")
    }

    func getAllItemsGroupedByTagAsync() async throws -> [String: [TaggedItemModel]] {
        var groups: [String: [TaggedItemModel]] = [:]
        for uid in settings.fileTagList.compactMap(\.uid) {
            groups[uid] = try await getItemsForTagAsync(uid)
        }
        return groups
    }

    // macOS: the tag index lookup -> Spotlight, as Finder's tag sidebar does.
    // ponytail: unindexed places (/tmp, dot folders, excluded volumes) are not found; walk them if that matters.
    private func taggedItems(_ query: String) async throws -> [TaggedItemModel] {
        var items: [TaggedItemModel] = []
        for path in await Self.spotlightPaths(query) where !trash.isUnderTrashBin(path) {
            try Task.checkCancellation()
            guard let tags = try? FileTagsHelper.readFileTag(path), !tags.isEmpty,
                  let storable = try await storage.tryGetStorableAsync(path) else { continue }
            items.append(.init(tagUids: tags, storable: storable))
        }
        return items
    }

    @concurrent
    private nonisolated static func spotlightPaths(_ string: String) async -> [String] {
        guard let query = MDQueryCreate(nil, string as CFString, nil, nil) else { return [] }
        MDQuerySetSearchScope(query, [kMDQueryScopeComputer] as CFArray, 0)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
        return (0..<MDQueryGetResultCount(query)).compactMap { index in
            MDItemCopyAttribute(unsafeBitCast(MDQueryGetResultAtIndex(query, index), to: MDItem.self), kMDItemPath) as? String
        }.sorted()
    }
}
