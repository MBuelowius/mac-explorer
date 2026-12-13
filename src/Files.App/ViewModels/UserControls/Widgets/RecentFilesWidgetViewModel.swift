// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

final class RecentFilesWidgetViewModel: BaseWidgetViewModel {
    private let recent = Ioc.default.getRequiredService(IWindowsRecentItemsService.self)
    private let folders = Ioc.default.getRequiredService(IFoldersSettingsService.self)
    private var subscriptions: Set<AnyCancellable> = []
    var items: [RecentItem] { recent.recentFiles }

    override init(shell: BaseShellPage) {
        super.init(shell: shell)
        recent.recentFilesChanged.sink { [weak self] in self?.changed.send() }.store(in: &subscriptions)
        folders.propertyChanged.filter { $0 == "ShowFileExtensions" }
            .sink { [weak self] _ in self?.changed.send() }.store(in: &subscriptions)
    }

    override func refreshWidgetAsync() async {
        recent.updateRecentFiles()
    }

    func displayName(_ item: RecentItem) -> String {
        if folders.showFileExtensions { return item.name }
        let name = (item.name as NSString).deletingPathExtension
        return name.isEmpty ? item.name : name
    }

    func itemMenu(_ item: RecentItem) -> NSMenu {
        let menu = buildItemContextMenu(item, isFolder: false)
        menu.addItem(.separator())
        addMenuItem("RecentItemRemoveText", to: menu) { [weak self] in self?.recent.remove(item) }
        addMenuItem("RecentItemClearAllText", to: menu) { [weak self] in self?.recent.clear() }
        return menu
    }
}
