// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import FilesShared

// macOS: one shared instance instead of one per shell page; the page is passed per call.
@MainActor
final class FilesystemHelpers: IFilesystemHelpers, UIFilesystemHelpers, TransferHelpers {
    private let trash: any IStorageTrashBinService
    private let statusCenter: StatusCenterViewModel
    private let history: StorageHistoryWrapper?
    private let pasteboard: NSPasteboard
    private let ioc: Ioc

    init(trash: any IStorageTrashBinService, statusCenter: StatusCenterViewModel = StatusCenterViewModel(),
         history: StorageHistoryWrapper? = nil, pasteboard: NSPasteboard = .general, ioc: Ioc = .default) {
        self.trash = trash
        self.statusCenter = statusCenter
        self.history = history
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
                let itemType = try await StorageHelpers.getTypeFromPath(path)
                let result = try await trash.trashItemAsync(at: URL(fileURLWithPath: path))
                self.history?.record(.recycle, source: [StorageHelpers.fromPathAndType(path, itemType)],
                                     destination: [StorageHelpers.fromPathAndType(result.path, itemType)])
                progress.fileName = (path as NSString).lastPathComponent
                progress.addProcessedItemsCount(1)
                progress.report()
            }
        }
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
        try await transferItemsAsync(.copy, source, destination, showDialog: showDialog, recordHistory: true)
    }

    @discardableResult
    func moveItemsAsync(_ source: [String], _ destination: [String], showDialog: Bool = false,
                        recordHistory: Bool = true) async throws -> ReturnResult {
        try await transferItemsAsync(.move, source, destination, showDialog: showDialog, recordHistory: recordHistory)
    }

    private func transferItemsAsync(_ operationType: FilesystemOperationType, _ source: [String], _ destination: [String],
                                    showDialog: Bool, recordHistory: Bool) async throws -> ReturnResult {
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
        let entries = source.indices.filter { collisions[$0] != .skip }
        if !entries.isEmpty {
            let move = operationType == .move
            let transferSources = entries.map { source[$0] }
            let transferTargets = entries.map { destination[$0] }
            let transferCollisions = entries.map { collisions[$0] }
            let result = try await StatusCenterHelper.runOperation(statusCenter, { center, result, count, size, cancel in
                if move {
                    StatusCenterHelper.addCard_Move(center, result, source: transferSources, destination: transferTargets,
                                                    itemsCount: count, totalSize: size, cancel: cancel)
                } else {
                    StatusCenterHelper.addCard_Copy(center, result, source: transferSources, destination: transferTargets,
                                                    itemsCount: count, totalSize: size, cancel: cancel)
                }
            }) { progress in
                let sizes = await FilesystemOperations.discover(transferSources, progress)
                for index in transferSources.indices {
                    do {
                        let source = transferSources[index]
                        let collision = transferCollisions[index]
                        let written = try await FilesystemOperations.transferItem(
                            source, transferTargets[index], collision, move: move, progress: progress, size: sizes[index])
                        // Replacing an item can merge directories or discard the old destination, so it has no safe inverse.
                        if recordHistory, collision != .replaceExisting, let written, written != source {
                            self.history?.record(move ? .move : .copy,
                                                 source: [StorageHelpers.fromPathAndType(source, nil)],
                                                 destination: [StorageHelpers.fromPathAndType(written, nil)])
                        }
                    } catch where Self.isAccessDenied(error) {
                        guard await self.requestAdminOperation() else { throw CancellationError() }
                        try Task.checkCancellation()
                        let remaining = transferSources.indices.dropFirst(index).map { i in
                            let replace = transferCollisions[i] == .replaceExisting
                            let target = replace ? transferTargets[i] : FilesystemOperations.getIncrementalName(transferTargets[i])
                            return [transferSources[i], target, replace ? "1" : "0"]
                        }
                        try await FilesystemOperations.runElevatedAsync(move ? .move : .copy, remaining)
                        break
                    }
                }
            }
            if result == .cancelled { return .cancelled }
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

    func createFileFromDialogResultTypeAsync(_ itemType: AddItemDialogItemType, _ itemInfo: ShellNewEntry?,
                                             in page: any IShellPage) async throws {
        guard let currentPath = page.workingDirectory, itemType == .folder || itemType == .file else { return }
        // Skip rename dialog when ShellNewEntry has a Command
        var userInput: String?
        if itemType != .file || itemInfo?.command == nil {
            let dialog = DynamicDialogFactory.getForCreateItemDialog(
                (itemType == .folder ? "Folder" : "File").getLocalizedResource().lowercased(), itemInfo?.name)
            _ = await dialog.showAsync()
            guard dialog.viewModel.dynamicResult == .primary else { return }
            userInput = (dialog.viewModel.additionalData as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
        }
        let created: String
        do {
            if itemType == .folder {
                created = try await FilesystemOperations.createAsync(
                    (currentPath as NSString).appendingPathComponent(userInput ?? "NewFolder".getLocalizedResource()), .directory)
            } else {
                let name = (userInput ?? itemInfo?.name ?? "NewFile".getLocalizedResource()) + (itemInfo?.extension ?? "")
                let path = (currentPath as NSString).appendingPathComponent(name)
                if let template = itemInfo?.template {
                    created = FilesystemOperations.getIncrementalName(path)
                    try FileManager.default.copyItem(atPath: template, toPath: created)
                } else {
                    created = try await FilesystemOperations.createAsync(path, .file)
                }
            }
        } catch where Self.isAccessDenied(error) {
            _ = await DialogDisplayHelper.showDialogAsync("AccessDenied".getLocalizedResource(),
                                                          "AccessDeniedCreateDialogText".getLocalizedResource())
            return
        }
        history?.record(.createNew, source: [StorageHelpers.fromPathAndType(created, itemType == .folder ? .directory : .file)])
        // macOS: upstream adds the item to Windows recent items; the port's recents come from Spotlight use dates.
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

extension FilesystemHelpers: UIFilesystemShortcutHelpers {
    func createShortcutAsync(_ items: [ListedItem], in page: any IShellPage) async throws {
        guard let currentPath = page.workingDirectory else { return }
        for selectedItem in items {
            guard let target = selectedItem.itemPath else { continue }
            await createLink(currentPath, Self.getShortcutNamingPreference(selectedItem.name), target)
        }
        await page.refreshClick()
    }

    func createShortcutFromDialogAsync(in page: any IShellPage) async throws {
        guard let currentPath = page.workingDirectory, let dialogService else { return }
        let viewModel = CreateShortcutDialogViewModel(currentPath)
        guard await dialogService.showDialogAsync(viewModel) == .primary else { return }
        if !viewModel.shortcutCreatedSuccessfully {
            _ = await handleShortcutCannotBeCreated(viewModel.shortcutCompleteName, viewModel.fullPath)
        }
        await page.refreshClick()
    }

    func pasteItemAsShortcutAsync(_ path: String, in page: any IShellPage) async throws {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        for url in urls {
            await createLink(path, Self.getShortcutNamingPreference(url.lastPathComponent), url.path)
        }
        await page.refreshClick()
    }

    // macOS: the Explorer NamingTemplates registry value -> upstream's default template, without ".lnk".
    static func getShortcutNamingPreference(_ itemName: String?) -> String {
        "ShortcutCreateNewSuffix".getLocalizedFormatResource(itemName ?? "")
    }

    private func createLink(_ directory: String, _ fileName: String, _ target: String) async {
        let filePath = FilesystemOperations.getIncrementalName((directory as NSString).appendingPathComponent(fileName))
        if !FilesystemOperations.createOrUpdateLink(filePath, target) {
            _ = await handleShortcutCannotBeCreated(fileName, target)
        }
    }

    func handleShortcutCannotBeCreated(_ shortcutName: String, _ destinationPath: String?) async -> Bool {
        guard await DialogDisplayHelper.showDialogAsync(
            "CannotCreateShortcutDialogTitle".getLocalizedResource(), "CannotCreateShortcutDialogMessage".getLocalizedResource(),
            primaryText: "Create".getLocalizedResource(), secondaryText: "Cancel".getLocalizedResource()) else { return false }
        let desktop = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask)[0].path
        let shortcutPath = FilesystemOperations.getIncrementalName((desktop as NSString).appendingPathComponent(shortcutName))
        return FilesystemOperations.createOrUpdateLink(shortcutPath, destinationPath ?? "")
    }
}
