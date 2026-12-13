// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

final class FileTagsWidgetViewModel: BaseWidgetViewModel {
    private let fileTags = Ioc.default.getRequiredService(IFileTagsService.self)
    private var subscription: AnyCancellable?
    private var refreshGeneration = 0
    private(set) var containers: [WidgetFileTagsContainerItem] = []

    override init(shell: BaseShellPage) {
        super.init(shell: shell)
        let tagSettings = Ioc.default.getRequiredService(IFileTagsSettingsService.self)
        subscription = tagSettings.onTagsUpdated.sink { [weak self] in
            Task { await self?.refreshWidgetAsync() }
        }
    }

    override func refreshWidgetAsync() async {
        refreshGeneration += 1
        let request = refreshGeneration
        do {
            let grouped = try await fileTags.getAllItemsGroupedByTagAsync()
            let tags = await fileTags.getTagsAsync()
            guard request == refreshGeneration, !Task.isCancelled else { return }
            containers = tags.compactMap { tag in
                guard let uid = tag.uid, let name = tag.name else { return nil }
                return WidgetFileTagsContainerItem(uid: uid, name: name, color: tag.color, items: grouped[uid, default: []])
            }
            changed.send()
        } catch { logRefreshError(error) }
    }

    func openAll(_ container: WidgetFileTagsContainerItem) {
        activatePane()
        let tags = Ioc.default.getRequiredService(ITagsContext.self)
        let entries = container.tags.compactMap { tag in tag.path.map { (path: $0, isFolder: tag.isFolder) } }
        let command = commands.openAllTagged
        guard !entries.isEmpty else { return }
        Task {
            tags.taggedItems = entries
            defer { if tags.taggedItems.elementsEqual(entries, by: ==) { tags.taggedItems = [] } }
            do { if command.isExecutable { try await command.executeAsync() } }
            catch { showError(error) }
        }
    }
}
