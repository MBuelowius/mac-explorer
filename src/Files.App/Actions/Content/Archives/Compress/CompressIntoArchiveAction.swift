// Copyright (c) Files Community
// Licensed under the MIT License.

final class CompressIntoArchiveAction: BaseCompressArchiveAction {
    override var label: String { "CreateArchive".getLocalizedResource() }

    override var description: String { "CompressIntoArchiveDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override func executeAsync(_ parameter: Any?) async throws {
        guard content.shellPage != nil else { return }
        let (sources, directory, fileName) = try getDestination()
        let dialog = CreateArchiveDialog()
        dialog.fileName = fileName
        let result = await dialog.showAsync()
        guard dialog.canCreate, result == .primary else { return }
        let compressionModel = CompressArchiveModel(
            sources, directory, dialog.fileName, cpuThreads: dialog.cpuThreads, password: dialog.password,
            fileFormat: dialog.fileFormat, compressionLevel: dialog.compressionLevel, splittingSize: dialog.splittingSize,
            dictionarySize: dialog.dictionarySize, wordSize: dialog.wordSize)
        _ = await storageArchiveService?.compressAsync(compressionModel)
    }
}
