// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

final class CompressIntoZipAction: BaseCompressArchiveAction {
    override var label: String {
        "CreateNamedArchive".getLocalizedFormatResource("\(storageArchiveService?.generateArchiveNameFromItems(content.selectedItems) ?? "").zip")
    }

    override var extendedLabel: String { "CompressIntoZip".getLocalizedResource() }

    override var description: String { "CompressIntoZipDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override func executeAsync(_ parameter: Any?) async throws {
        guard content.shellPage != nil else { return }
        let (sources, directory, fileName) = try getDestination()
        let compressionModel = CompressArchiveModel(sources, directory, fileName,
                                                    cpuThreads: ProcessInfo.processInfo.activeProcessorCount, fileFormat: .zip)
        _ = await storageArchiveService?.compressAsync(compressionModel)
    }
}
