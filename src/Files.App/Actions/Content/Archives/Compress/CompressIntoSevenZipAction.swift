// Copyright (c) Files Community
// Licensed under the MIT License.

final class CompressIntoSevenZipAction: BaseCompressArchiveAction {
    override var label: String { "CreateNamedArchive".getLocalizedFormatResource(archiveName + ".7z") }

    override var description: String { "CompressIntoSevenZipDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override var extendedLabel: String { "CompressIntoSevenZip".getLocalizedResource() }

    override var format: ArchiveFormats? { .sevenZip }
}
