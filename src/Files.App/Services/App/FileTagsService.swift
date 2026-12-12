// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesShared
import FilesStorage
import Foundation

final class FileTagsService: IFileTagsService {
    private let settings: any IFileTagsSettingsService
    private let storage: any IStorageService
    private let trash: any IStorageTrashBinService
    private let database: FileTagsDatabase

    init(settings: any IFileTagsSettingsService, storage: any IStorageService, trash: any IStorageTrashBinService, directory: URL) {
        self.settings = settings
        self.storage = storage
        self.trash = trash
        database = FileTagsDatabase(directory: directory)
    }

    func isSupportedAsync() async -> Bool { true }

    func setFileTagAsync(_ storable: any IStorable, _ tagUids: [String]) async throws {
        try Task.checkCancellation()
        var seen = Set<String>()
        let tags = tagUids.filter { seen.insert($0).inserted }
        let path = URL(fileURLWithPath: storable.id).standardizedFileURL.path
        guard storable.id.hasPrefix("/"), !storable.id.utf8.contains(0) else {
            throw CocoaError(.fileWriteInvalidFileName)
        }
        let previous = try FileTagsHelper.readFileTag(path)
        if tags != previous { try FileTagsHelper.writeFileTag(path, tags) }
        do {
            try database.setTags(path, tags)
        } catch {
            if tags != previous {
                do { try FileTagsHelper.writeFileTag(path, previous) }
                catch { FileLoggerProvider().createLogger("FileTags").error("Could not restore file tags after an index write failed") }
            }
            throw error
        }
    }

    func getTagsAsync() async -> [TagViewModel] { settings.fileTagList }

    func getItemsForTagAsync(_ tagUid: String) async throws -> [TaggedItemModel] {
        try await getAllFileTagsAsync().filter {
            $0.tagUids.contains(tagUid) && !trash.isUnderTrashBin($0.storable.id)
        }
    }

    func getAllFileTagsAsync() async throws -> [TaggedItemModel] {
        var items: [TaggedItemModel] = []
        for path in try database.getAll().keys.sorted() {
            try Task.checkCancellation()
            guard let tags = try? FileTagsHelper.readFileTag(path), !tags.isEmpty,
                  let storable = try await storage.tryGetStorableAsync(path) else { continue }
            items.append(.init(tagUids: tags, storable: storable))
        }
        return items
    }

    func getAllItemsGroupedByTagAsync() async throws -> [String: [TaggedItemModel]] {
        var groups: [String: [TaggedItemModel]] = [:]
        for item in try await getAllFileTagsAsync() where !trash.isUnderTrashBin(item.storable.id) {
            for uid in item.tagUids { groups[uid, default: []].append(item) }
        }
        return groups
    }
}
