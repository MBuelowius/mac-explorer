// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: one shared instance instead of one per shell page; the page is passed per call.
@MainActor
final class FilesystemHelpers: IFilesystemHelpers, UIFilesystemHelpers, TransferHelpers {
    private let trash: any IStorageTrashBinService
    private let statusCenter: StatusCenterViewModel
    private let pasteboard: NSPasteboard

    init(trash: any IStorageTrashBinService, statusCenter: StatusCenterViewModel = StatusCenterViewModel(),
         pasteboard: NSPasteboard = .general) {
        self.trash = trash
        self.statusCenter = statusCenter
        self.pasteboard = pasteboard
    }

    func deleteItemsAsync(_ paths: [String], confirmationPolicy: DeleteConfirmationPolicies,
                          permanently: Bool, in page: any IShellPage) async throws {
        guard let first = paths.first else { return }
        let deleteFromRecycleBin = paths.contains { trash.isUnderTrashBin($0) }
        let canBeSentToBin = deleteFromRecycleBin ? false : await trash.canGoTrashBin(first)
        let permanently = permanently || !canBeSentToBin
        if confirmationPolicy == .always || confirmationPolicy == .permanentOnly && permanently {
            guard await confirmDelete(paths.count, permanently: permanently, in: page) else { return }
        }
        try await deleteItemsAsync(paths, permanently: permanently)
    }

    // macOS: SHFileOperation recycle -> the trash service, which records each item's origin for Restore.
    func deleteItemsAsync(_ paths: [String], permanently: Bool) async throws {
        if permanently {
            try await StatusCenterHelper.runOperation(statusCenter, {
                StatusCenterHelper.addCard_Delete($0, $1, source: paths, itemsCount: $2, totalSize: $3, cancel: $4)
            }) { progress in try await FilesystemOperations.deleteItemsAsync(paths, progress: progress) }
            return
        }
        let trash = trash
        try await StatusCenterHelper.runOperation(statusCenter, {
            StatusCenterHelper.addCard_Recycle($0, $1, source: paths, itemsCount: $2, totalSize: $3, cancel: $4)
        }) { progress in
            progress.itemsCount = Int64(paths.count)
            progress.enumerationCompleted = true
            for path in paths {
                try Task.checkCancellation()
                _ = try await trash.trashItemAsync(at: URL(fileURLWithPath: path))
                progress.fileName = (path as NSString).lastPathComponent
                progress.addProcessedItemsCount(1)
                progress.report()
            }
        }
    }

    func copyItemsAsync(_ source: [String], _ destination: [String]) async throws {
        try await StatusCenterHelper.runOperation(statusCenter, {
            StatusCenterHelper.addCard_Copy($0, $1, source: source, destination: destination, itemsCount: $2, totalSize: $3, cancel: $4)
        }) { progress in _ = try await FilesystemOperations.copyItemsAsync(source, destination, progress: progress) }
    }

    func moveItemsAsync(_ source: [String], _ destination: [String]) async throws {
        try await StatusCenterHelper.runOperation(statusCenter, {
            StatusCenterHelper.addCard_Move($0, $1, source: source, destination: destination, itemsCount: $2, totalSize: $3, cancel: $4)
        }) { progress in _ = try await FilesystemOperations.moveItemsAsync(source, destination, progress: progress) }
    }

    func executeTransferAsync(_ paths: [String], in page: any IShellPage, move: Bool) async throws {
        try BaseTransferItemAction.copy(paths, move: move, to: pasteboard)
    }

    func pasteItemAsync(_ path: String, in page: any IShellPage) async throws {
        try await performOperationTypeAsync(path)
        await page.refreshIfNoWatcherExistsAsync()
    }

    // macOS: Windows clipboard DataPackageView -> file URLs on the pasteboard, moved when they carry the cut marker.
    func performOperationTypeAsync(_ destination: String) async throws {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !urls.isEmpty else { return }
        let source = urls.map(\.path)
        let targets = source.map { (destination as NSString).appendingPathComponent(($0 as NSString).lastPathComponent) }
        if pasteboard.data(forType: BaseTransferItemAction.cutType) != nil {
            try await moveItemsAsync(source, targets)
            pasteboard.clearContents()
        } else {
            try await copyItemsAsync(source, targets)
        }
    }

    // ponytail: no name dialog yet; the item is created with the default name.
    // CreateItemDialog comes with the dialogs milestone.
    func createFileFromDialogResultTypeAsync(_ type: AddItemDialogItemType, in page: any IShellPage) async throws {
        guard let directory = page.workingDirectory, type == .folder || type == .file else { return }
        let name = (type == .folder ? "NewFolder" : "NewFile").getLocalizedResource()
        let created = try await FilesystemOperations.createAsync(
            (directory as NSString).appendingPathComponent(name), type == .folder ? .directory : .file)
        await selectNewItem(created, in: page)
    }

    func createFolderWithSelectionAsync(_ items: [ListedItem], in page: any IShellPage) async throws {
        guard let directory = page.workingDirectory else { return }
        let source = try items.map { try $0.getRequiredPath() }
        let folder = try await FilesystemOperations.createAsync(
            (directory as NSString).appendingPathComponent("NewFolder".getLocalizedResource()), .directory)
        try await moveItemsAsync(source, source.map { (folder as NSString).appendingPathComponent(($0 as NSString).lastPathComponent) })
        await selectNewItem(folder, in: page)
    }

    private func selectNewItem(_ path: String, in page: any IShellPage) async {
        await page.refreshClick()
        await page.selectItem(path)
    }

    // ponytail: a plain NSAlert; upstream's FileSystemDialog (item list, permanent toggle) comes with the dialogs milestone.
    private func confirmDelete(_ count: Int, permanently: Bool, in page: any IShellPage) async -> Bool {
        let alert = NSAlert()
        alert.messageText = "DeleteItemsDialogTitle".getLocalizedFormatResource(count)
        alert.informativeText = "DeleteItemsDialogSubtitle".getLocalizedFormatResource(count)
        alert.addButton(withTitle: (permanently ? "DeletePermanently" : "Delete").getLocalizedResource())
        alert.addButton(withTitle: "Cancel".getLocalizedResource())
        alert.buttons[0].hasDestructiveAction = permanently
        guard let window = (page as? NSView)?.window else { return alert.runModal() == .alertFirstButtonReturn }
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }
}
