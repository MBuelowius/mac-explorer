// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesShared
import Foundation

final class DecompressArchiveAction: BaseDecompressArchiveAction {
    override var label: String { "ExtractFiles".getLocalizedResource() }

    override var description: String { "DecompressArchiveDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override var accessKey: String { "E" }

    override var hotKey: HotKey { HotKey(.e, .ctrl) }

    override func executeAsync(_ parameter: Any?) async throws {
        guard let shellPage = content.shellPage, let service = storageArchiveService, let archive = archivePath else { return }
        let isArchiveEncrypted = await service.isEncryptedAsync(archive)
        let isArchiveEncodingUndetermined = await service.isEncodingUndeterminedAsync(archive)
        let detectedEncoding = isArchiveEncodingUndetermined ? await service.detectEncodingAsync(archive) : nil

        let viewModel = DecompressArchiveDialogViewModel(archive)
        viewModel.isArchiveEncrypted = isArchiveEncrypted
        viewModel.isArchiveEncodingUndetermined = isArchiveEncodingUndetermined
        viewModel.showPathSelection = true
        viewModel.detectedEncoding = detectedEncoding
        guard await DecompressArchiveDialog(viewModel).showAsync() == .primary else { return }

        let password = isArchiveEncrypted ? viewModel.password ?? "" : ""
        // Check if archive still exists
        guard FilesystemOperations.exists(archive) else { return }
        var destinationFolderPath = viewModel.destinationFolderPath
        // Save extraction location for future use
        saveExtractionLocation(destinationFolderPath)
        // macOS: upstream creates a typed destination inside the archive's folder under the typed name; here it is
        // created where the typed path points, with the same unique-name rule.
        if viewModel.destinationFolder != destinationFolderPath {
            let parent = (destinationFolderPath as NSString).deletingLastPathComponent
            guard let folder = Self.createUniqueFolder(parent, (destinationFolderPath as NSString).lastPathComponent) else { return }
            destinationFolderPath = folder
        }
        _ = await service.decompressAsync(archive, destinationFolderPath, password: password, encoding: viewModel.selectedEncoding.code)
        if viewModel.openDestinationFolderOnCompletion {
            shellPage.navigateToPath(destinationFolderPath)
        }
    }

    override var canDecompressInsideArchive: Bool {
        content.pageType == .zipFolder && !content.hasSelection
            && content.folder?.itemPath.map { FileExtensionHelpers.isZipFile(($0 as NSString).pathExtension) } == true
    }

    override var canDecompressSelectedItems: Bool { content.selectedItems.count == 1 && super.canDecompressSelectedItems }

    private var archivePath: String? {
        if let path = content.selectedItem?.itemPath, !path.isEmpty { return path }
        return content.pageType == .zipFolder && !content.hasSelection ? content.folder?.itemPath : nil
    }

    private func saveExtractionLocation(_ path: String) {
        let settings = ioc.getRequiredService(IGeneralSettingsService.self)
        settings.previousArchiveExtractionLocations = Array(([path] + (settings.previousArchiveExtractionLocations ?? [])
            .filter { $0 != path }).prefix(10))
    }
}
