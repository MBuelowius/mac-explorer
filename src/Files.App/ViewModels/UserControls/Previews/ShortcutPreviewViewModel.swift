// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

final class ShortcutPreviewViewModel: BasePreviewModel {
    override func loadPreviewAndDetailsAsync() async throws -> [FileProperty] {
        guard let item = item as? any IShortcutItem else { throw CocoaError(.fileReadUnknown) }
        // macOS: aliases and symbolic links carry no launch arguments, so upstream's Arguments row has no value here.
        let details = [
            Self.getFileProperty("PropertyParsingPath", item.itemPath),
            Self.getFileProperty("PropertyItemName", item.name),
            Self.getFileProperty("PropertyItemTypeText", item.itemType),
            Self.getFileProperty("PropertyItemTarget", item.targetPath)
        ]
        fileImage = await Self.loadThumbnailAsync(item.itemPath)
        return details
    }

    override func loadAsync() async throws {
        item.fileDetails = try await loadPreviewAndDetailsAsync()
    }
}
