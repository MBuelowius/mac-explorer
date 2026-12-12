// Copyright (c) Files Community
// Licensed under the MIT License.

final class CompressIntoZipAction: BaseCompressArchiveAction {
    override var label: String { "CreateNamedArchive".getLocalizedFormatResource(archiveName + ".zip") }

    override var description: String { "CompressIntoZipDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override var extendedLabel: String { "CompressIntoZip".getLocalizedResource() }

    override var format: ArchiveFormats? { .zip }
}
