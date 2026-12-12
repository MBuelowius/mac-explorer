// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Observation

@MainActor
@Observable
final class FileTagsManager {
    let dataChanged = PassthroughSubject<[FileTagItem], Never>()
    private(set) var fileTags: [FileTagItem] = []
    private let settings: any IFileTagsSettingsService
    @ObservationIgnored private var subscription: AnyCancellable?

    init(settings: any IFileTagsSettingsService) {
        self.settings = settings
        updateFileTags()
        subscription = settings.onTagsUpdated.sink { [weak self] in self?.updateFileTags() }
    }

    func updateFileTags() {
        var queries = Set<String>()
        fileTags = settings.fileTagList.compactMap { tag in
            guard let name = tag.name else { return nil }
            let term = name.contains(where: { $0 == " " || $0 == "\"" || $0 == "," })
                ? "\"\(name.replacingOccurrences(of: "\"", with: "\"\""))\""
                : name
            let query = "tag:\(term)"
            guard queries.insert(query).inserted else { return nil }
            let item = FileTagItem(text: name, path: query, fileTag: tag)
            item.menuOptions = ContextMenuOptions(isLocationItem: true)
            return item
        }
        dataChanged.send(fileTags)
    }
}
