// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
class BaseDecompressArchiveAction: BaseUIAction {
    unowned let ioc: Ioc
    var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }
    var storageArchiveService: (any IStorageArchiveService)? { ioc.getService(IStorageArchiveService.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "" }
    var description: String { "" }
    var category: ActionCategory { .archive }
    var accessKey: String { "" }
    var hotKey: HotKey { .none }
    var isAccessibleGlobally: Bool { true }
    var isExecutable: Bool {
        (isContextPageTypeAdaptedToCommand && canDecompressSelectedItems || canDecompressInsideArchive) && canShowDialog
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(IStorageArchiveService.self) }

    func executeAsync(_ parameter: Any?) async throws {}

    var isContextPageTypeAdaptedToCommand: Bool {
        ![.recycleBin, .zipFolder, .releaseNotes, .settings, .none].contains(content.pageType)
    }

    func decompressArchiveHereAsync(smart: Bool = false) async {
        guard let service = storageArchiveService, let currentFolderPath = content.shellPage?.workingDirectory else { return }
        for selectedItem in content.selectedItems {
            guard let archive = selectedItem.itemPath, let password = await askPasswordAsync(archive) else { return }
            var destinationFolderPath = currentFolderPath
            if smart, await isMultipleItems(archive) {
                guard let folder = Self.createUniqueFolder(currentFolderPath, Self.nameWithoutExtension(archive)) else { continue }
                destinationFolderPath = folder
            }
            _ = await service.decompressAsync(archive, destinationFolderPath, password: password, encoding: nil)
        }
    }

    // An empty string when the archive is not encrypted, nil when the user cancelled the password prompt.
    func askPasswordAsync(_ archive: String) async -> String? {
        guard await storageArchiveService?.isEncryptedAsync(archive) == true else { return "" }
        let viewModel = DecompressArchiveDialogViewModel(archive)
        viewModel.isArchiveEncrypted = true
        viewModel.showPathSelection = false
        guard await DecompressArchiveDialog(viewModel).showAsync() == .primary else { return nil }
        return viewModel.password ?? ""
    }

    // Creates the folder, with a " (n)" suffix when the name is taken.
    static func createUniqueFolder(_ parentFolderPath: String, _ name: String) -> String? {
        let path = FilesystemOperations.getIncrementalName((parentFolderPath as NSString).appendingPathComponent(name))
        return (try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: false)) != nil ? path : nil
    }

    static func nameWithoutExtension(_ path: String) -> String {
        ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    var canDecompressInsideArchive: Bool { false }

    var canDecompressSelectedItems: Bool { storageArchiveService?.canDecompress(content.selectedItems) == true }

    private func isMultipleItems(_ archive: String) async -> Bool {
        guard let entries = try? await storageArchiveService?.getArchiveFileDataAsync(archive) else { return true }
        let topLevelSegments = entries.compactMap { entry in
            entry.fileName.split(whereSeparator: { $0 == "/" || $0 == "\\" }).first { $0 != "." && $0 != ".." }
        }
        return Set(topLevelSegments).count > 1
    }
}
