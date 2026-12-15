// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: one shared instance instead of one per shell page; the page is passed per call.
@MainActor
final class FilesystemHelpers: IFilesystemHelpers, UIFilesystemHelpers, TransferHelpers {
    private let trash: any IStorageTrashBinService
    private let pasteboard: NSPasteboard
    private let ioc: Ioc

    init(trash: any IStorageTrashBinService, pasteboard: NSPasteboard = .general, ioc: Ioc = .default) {
        self.trash = trash
        self.pasteboard = pasteboard
        self.ioc = ioc
    }

    // macOS: Windows' reserved characters and device names -> what APFS and HFS+ refuse: "/" and NUL in a name,
    // "." and "..", and names longer than 255 bytes.
    static let restrictedCharacters: Set<Character> = ["/", "\0"]

    static func isValidForFilename(_ name: String) -> Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !containsRestrictedCharacters(name)
            && name != "." && name != ".." && name.utf8.count <= 255
    }

    static func containsRestrictedCharacters(_ input: String) -> Bool { input.contains(where: restrictedCharacters.contains) }

    static func filterRestrictedCharacters(_ input: String) -> String { input.filter { !restrictedCharacters.contains($0) } }

    private var dialogService: (any IDialogService)? { ioc.getService(IDialogService.self) }

    func deleteItemsAsync(_ paths: [String], confirmationPolicy: DeleteConfirmationPolicies,
                          permanently: Bool, in page: any IShellPage) async throws {
        guard let first = paths.first else { return }
        let deleteFromRecycleBin = paths.contains { trash.isUnderTrashBin($0) }
        let canBeSentToBin = deleteFromRecycleBin ? false : await trash.canGoTrashBin(first)
        var permanently = permanently
        if confirmationPolicy == .always || confirmationPolicy == .permanentOnly && (permanently || !canBeSentToBin) {
            let incomingItems = paths.map { path in
                // Items in the bin show their original names
                FileSystemDialogDefaultItemViewModel(
                    sourcePath: path, displayName: trash.originalPath(for: URL(fileURLWithPath: path)).map { ($0 as NSString).lastPathComponent })
            }
            let dialogViewModel = FileSystemDialogViewModel.getDialogViewModel(
                FileSystemDialogMode(isInDeleteMode: true), deleteOption: (canBeSentToBin ? permanently : true, canBeSentToBin),
                .delete, incomingItems, [])
            guard let dialogService, await dialogService.showDialogAsync(dialogViewModel) == .primary else { return }
            permanently = dialogViewModel.deletePermanently
        } else {
            permanently = permanently || !canBeSentToBin
        }
        do {
            try await deleteItemsAsync(paths, permanently: permanently)
        } catch where permanently && Self.isAccessDenied(error) {
            guard await requestAdminOperation() else { return }
            try await FilesystemOperations.runElevatedAsync(.delete, paths.map { [$0] })
        }
    }

    // macOS: SHFileOperation recycle -> the trash service, which records each item's origin for Restore.
    func deleteItemsAsync(_ paths: [String], permanently: Bool) async throws {
        guard !permanently else { return try await FilesystemOperations.deleteItemsAsync(paths) }
        for path in paths { _ = try await trash.trashItemAsync(at: URL(fileURLWithPath: path)) }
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
            guard try await moveItemsAsync(source, targets) != .cancelled else { return }
            pasteboard.clearContents()
        } else {
            try await copyItemsAsync(source, targets)
        }
    }

    @discardableResult
    func copyItemsAsync(_ source: [String], _ destination: [String], showDialog: Bool = false) async throws -> ReturnResult {
        try await transferItemsAsync(.copy, source, destination, showDialog: showDialog)
    }

    @discardableResult
    func moveItemsAsync(_ source: [String], _ destination: [String], showDialog: Bool = false) async throws -> ReturnResult {
        try await transferItemsAsync(.move, source, destination, showDialog: showDialog)
    }

    private func transferItemsAsync(_ operationType: FilesystemOperationType, _ source: [String], _ destination: [String],
                                    showDialog: Bool) async throws -> ReturnResult {
        var collisions = source.map { _ in FileNameConflictResolveOptionType.generateNewName }
        var itemsResult: [any IFileSystemDialogConflictItemViewModel] = []
        if let dialogService, let settings = ioc.getService(IGeneralSettingsService.self) {
            let result = await Self.getCollisions(operationType, source, destination, forceDialog: showDialog, settings: settings) {
                await dialogService.showDialogAsync($0)
            }
            guard !result.cancelOperation else { return .cancelled }
            (collisions, itemsResult) = (result.collisions, result.itemsResult)
        }
        // A custom name chosen in the dialog changes the item's destination.
        let destination = zip(source, destination).map { source, destination in
            itemsResult.first { $0.sourcePath == source }?.destinationPath ?? destination
        }
        let tooLarge = await Self.itemsTooLargeForDestination(source, destination)
        for index in source.indices where tooLarge.contains(source[index]) { collisions[index] = .skip }
        let move = operationType == .move
        for index in source.indices where collisions[index] != .skip {
            do {
                _ = move ? try await FilesystemOperations.moveItemsAsync([source[index]], [destination[index]], [collisions[index]])
                    : try await FilesystemOperations.copyItemsAsync([source[index]], [destination[index]], [collisions[index]])
            } catch where Self.isAccessDenied(error) {
                guard await requestAdminOperation() else { return .cancelled }
                let remaining = source.indices.filter { $0 >= index && collisions[$0] != .skip }.map { i in
                    let target = collisions[i] == .replaceExisting ? destination[i] : FilesystemOperations.getIncrementalName(destination[i])
                    return [source[i], target, collisions[i] == .replaceExisting ? "1" : "0"]
                }
                try await FilesystemOperations.runElevatedAsync(move ? .move : .copy, remaining)
                break
            }
        }
        if !tooLarge.isEmpty, let dialogService {
            _ = await dialogService.showDialogAsync(FileTooLargeDialogViewModel(tooLarge))
        }
        return .success
    }

    // Returns one option per source item: Skip for items left out, the chosen option for conflicts, and
    // GenerateNewName for items copied onto themselves.
    static func getCollisions(
        _ operationType: FilesystemOperationType, _ source: [String], _ destination: [String], forceDialog: Bool,
        settings: any IGeneralSettingsService, showDialog: (FileSystemDialogViewModel) async -> DialogResult
    ) async -> (collisions: [FileNameConflictResolveOptionType], cancelOperation: Bool, itemsResult: [any IFileSystemDialogConflictItemViewModel]) {
        var nonConflictingItems: [BaseFileSystemDialogItemViewModel] = []
        var conflictingItems: [BaseFileSystemDialogItemViewModel] = []
        var collisions: [String: FileNameConflictResolveOptionType] = [:]
        for (source, destination) in zip(source, destination) {
            let incomingItem = FileSystemDialogConflictItemViewModel(sourcePath: source, destinationPath: destination)
            collisions[source] = .generateNewName
            // Assume GenerateNewName when source and destination are the same
            if source != destination, FilesystemOperations.exists(destination) {
                incomingItem.conflictResolveOption = .generateNewName
                conflictingItems.append(incomingItem)
            } else {
                nonConflictingItems.append(incomingItem)
            }
        }
        var itemsResult: [any IFileSystemDialogConflictItemViewModel] = []
        let mustResolveConflicts = !conflictingItems.isEmpty
        if mustResolveConflicts || forceDialog {
            let dialogViewModel = FileSystemDialogViewModel.getDialogViewModel(
                FileSystemDialogMode(conflictsExist: mustResolveConflicts), deleteOption: (false, false), operationType,
                nonConflictingItems, conflictingItems, generalSettings: settings)
            let result = await showDialog(dialogViewModel)
            itemsResult = dialogViewModel.getItemsResult()
            // If there were conflicts, result buttons are different
            if mustResolveConflicts, result != .primary { return ([], true, itemsResult) }
            collisions = [:]
            for item in itemsResult {
                if let path = item.sourcePath, collisions[path] == nil { collisions[path] = item.conflictResolveOption }
            }
        }
        return (source.map { collisions[$0] ?? .skip }, false, itemsResult)
    }

    // macOS: the copy engine's FileTooLarge result -> a check before copying: FAT volumes hold no file of 4 GiB or more.
    @concurrent static func itemsTooLargeForDestination(_ source: [String], _ destination: [String]) async -> [String] {
        let limit: Int64 = 4 * 1024 * 1024 * 1024
        return zip(source, destination).compactMap { source, destination in
            let folder = URL(fileURLWithPath: (destination as NSString).deletingLastPathComponent)
            guard (try? folder.resourceValues(forKeys: [.volumeTypeNameKey]))?.volumeTypeName == "msdos" else { return nil }
            let url = URL(fileURLWithPath: source)
            let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.fileSizeKey]).map { Array($0) } ?? []
            let tooLarge = ([url] + files.compactMap { $0 as? URL }).contains {
                Int64((try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) >= limit
            }
            return tooLarge ? source : nil
        }
    }

    static func isAccessDenied(_ error: any Error) -> Bool {
        let error = error as NSError
        if error.domain == NSCocoaErrorDomain, [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains(error.code) { return true }
        let posix = error.userInfo[NSUnderlyingErrorKey] as? NSError ?? error
        return posix.domain == NSPOSIXErrorDomain && [EACCES, EPERM].contains(Int32(posix.code))
    }

    private func requestAdminOperation() async -> Bool {
        await dialogService?.showDialogAsync(ElevateConfirmDialogViewModel()) == .primary
    }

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
}
