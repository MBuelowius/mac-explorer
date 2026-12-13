// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class BaseLayoutViewModel {
    unowned let associatedInstance: BaseShellPage
    let commands = Ioc.default.getRequiredService(ICommandManager.self)
    let folders = Ioc.default.getRequiredService(IFoldersSettingsService.self)
    let layoutSettings = Ioc.default.getRequiredService(ILayoutSettingsService.self)

    init(associatedInstance: BaseShellPage) {
        self.associatedInstance = associatedInstance
    }

    var selectedItems: [ListedItem] { associatedInstance.selectedItems }

    func setSelection(_ items: [ListedItem]) {
        associatedInstance.shellViewModel.setSelection(Set(items.compactMap(\.itemPath)))
    }

    func openSelection() {
        let page = associatedInstance
        page.owner?.activate(page)
        App.execute(commands.openItem, in: page.window)
    }

    func singleClickOpens(_ item: ListedItem) -> Bool {
        if item.isFolder && !item.isPackage {
            return folders.openFoldersWithSingleClick == .always
        }
        return folders.openFilesWithSingleClick == .always
    }
}
