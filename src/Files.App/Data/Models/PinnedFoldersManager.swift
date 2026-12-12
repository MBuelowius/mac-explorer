// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Foundation
import Observation

@MainActor
@Observable
final class PinnedFoldersManager {
    let dataChanged = PassthroughSubject<[LocationItem], Never>()
    private(set) var pinnedFolderItems: [LocationItem] = []
    private let quickAccessService: any IQuickAccessService
    @ObservationIgnored private var subscription: AnyCancellable?

    init(quickAccessService: any IQuickAccessService) {
        self.quickAccessService = quickAccessService
        updateItems(quickAccessService.pinnedFolders)
        subscription = quickAccessService.pinnedFoldersChanged.sink { [weak self] in self?.updateItems($0) }
    }

    var pinnedFolders: [String] { quickAccessService.pinnedFolders }

    private func updateItems(_ paths: [String]) {
        let existing = Dictionary(uniqueKeysWithValues: pinnedFolderItems.compactMap { item in item.path.map { ($0, item) } })
        let defaults = Dictionary(uniqueKeysWithValues: QuickAccessService.defaultPinnedFolders.map { ($0.path, $0.key) })
        pinnedFolderItems = paths.map { path in
            if let item = existing[path] { return item }
            let name = defaults[path]?.getLocalizedResource() ?? FileManager.default.displayName(atPath: path)
            let item = LocationItem(text: name, path: path, section: .pinned)
            item.hasUnrealizedChildren = true
            item.menuOptions = ContextMenuOptions(isLocationItem: true, showUnpinItem: true, showProperties: true)
            return item
        }
        dataChanged.send(pinnedFolderItems)
    }
}
