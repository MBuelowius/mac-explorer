// Copyright (c) Files Community
// Licensed under the MIT License.

final class CompressIntoArchiveAction: BaseCompressArchiveAction {
    override var label: String { "CreateArchive".getLocalizedResource() }

    override var description: String { "CompressIntoArchiveDescription".getLocalizedFormatResource(content.selectedItems.count) }
}
