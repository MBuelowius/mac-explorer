// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

final class CompressIntoSevenZipAction: BaseCompressArchiveAction {
    override var label: String {
        "CreateNamedArchive".getLocalizedFormatResource("\(storageArchiveService?.generateArchiveNameFromItems(content.selectedItems) ?? "").7z")
    }

    override var extendedLabel: String { "CompressIntoSevenZip".getLocalizedResource() }

    override var description: String { "CompressIntoSevenZipDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override func executeAsync(_ parameter: Any?) async throws {
        guard content.shellPage != nil else { return }
        let (sources, directory, fileName) = try getDestination()
        let compressionModel = CompressArchiveModel(sources, directory, fileName,
                                                    cpuThreads: ProcessInfo.processInfo.activeProcessorCount, fileFormat: .sevenZip)
        _ = await storageArchiveService?.compressAsync(compressionModel)
    }
}
