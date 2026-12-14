// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesStorage

@MainActor
protocol IFileTagsService {
    func isSupportedAsync() async -> Bool
    func setFileTagAsync(_ storable: any IStorable, _ tagUids: [String]) async throws
    func getTagsAsync() async -> [TagViewModel]
    func getItemsForTagAsync(_ tagUid: String) async throws -> [TaggedItemModel]
    func getAllFileTagsAsync() async throws -> [TaggedItemModel]
    func getAllItemsGroupedByTagAsync() async throws -> [String: [TaggedItemModel]]
    func retagFilesAsync(_ oldName: String, _ newTag: String?) async
}
