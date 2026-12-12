// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

final class DecompressArchiveToChildFolderAction: BaseDecompressArchiveAction {
    override var label: String { labelForDestination }

    override var description: String { "DecompressArchiveToChildFolderDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override var accessKey: String { "C" }

    override var destination: ArchiveExtractionDestination { .childFolder }

    private var labelForDestination: String {
        let fileName = content.selectedItem?.itemPath.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }
        return "BaseLayoutItemContextFlyoutExtractToChildFolder".getLocalizedFormatResource(content.selectedItems.count > 1 ? "*" : fileName ?? "")
    }
}
