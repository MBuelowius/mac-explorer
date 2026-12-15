// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

struct RestoreRecycleBinAction: IAction {
    unowned let ioc: Ioc

    private var window: any IWindowContext { ioc.getRequiredService(IWindowContext.self) }

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var trash: any IStorageTrashBinService { ioc.getRequiredService(IStorageTrashBinService.self) }

    var label: String { "Restore".getLocalizedResource() }

    var description: String { "RestoreRecycleBinDescription".getLocalizedFormatResource(content.selectedItems.count) }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.RestoreDeleted") }

    var isExecutable: Bool {
        window.canShowDialog && content.pageType == .recycleBin && content.hasSelection
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(IDialogService.self) }

    func executeAsync(_ parameter: Any?) async throws {
        let items = content.selectedItems.compactMap { $0 as? RecycleBinItem }
        let paths = try items.map { URL(fileURLWithPath: try $0.getRequiredPath()) }
        guard !paths.isEmpty else { return }
        let dialog = try ioc.getCommandService(IDialogService.self)
        guard try await dialog.confirmAsync(title: "ConfirmRestoreSelectionBinDialogTitle".getLocalizedResource(),
                                              message: "ConfirmRestoreSelectionBinDialogContent".getLocalizedFormatResource(paths.count)) else { return }
        for path in paths {
            let itemType = try await StorageHelpers.getTypeFromPath(path.path)
            let original = trash.originalPath(for: path)
            try await trash.restoreTrashAsync(at: path)
            if let original {
                ioc.getService(StorageHistoryWrapper.self)?.record(.restore,
                    source: [StorageHelpers.fromPathAndType(path.path, itemType)],
                    destination: [StorageHelpers.fromPathAndType(original, itemType)])
            }
        }
    }
}
