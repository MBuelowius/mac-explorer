// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
protocol IFileTagsSettingsService: IBaseSettingsService {
    var onSettingImportedEvent: PassthroughSubject<Void, Never> { get }
    var onTagsUpdated: PassthroughSubject<Void, Never> { get }
    var fileTagList: [TagViewModel] { get set }

    func getTagById(_ uid: String) -> TagViewModel?
    func getTagsByIds(_ uids: [String]?) -> [TagViewModel]?
    func getTagsByName(_ tagName: String) -> [TagViewModel]
    func createNewTag(_ newTagName: String, color: String)
    func editTag(_ uid: String, name: String, color: String)
    func deleteTag(_ uid: String)
    func exportSettings() -> Any
    func importSettings(_ input: Any) -> Bool
}
