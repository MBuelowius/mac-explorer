// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

final class DecompressArchiveToChildFolderAction: BaseDecompressArchiveAction {
    override var label: String {
        let name = content.selectedItems.count > 1 ? "*"
            : content.selectedItem.map { (($0.name ?? "") as NSString).deletingPathExtension } ?? ""
        return "BaseLayoutItemContextFlyoutExtractToChildFolder".getLocalizedFormatResource(name)
    }

    override var description: String { "DecompressArchiveToChildFolderDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override var accessKey: String { "C" }

    override func executeAsync(_ parameter: Any?) async throws {
        guard let service = storageArchiveService, let currentFolderPath = content.shellPage?.workingDirectory else { return }
        for selectedItem in content.selectedItems {
            guard let archive = selectedItem.itemPath, let password = await askPasswordAsync(archive) else { return }
            guard let destinationFolderPath = Self.createUniqueFolder(currentFolderPath, Self.nameWithoutExtension(archive)) else { continue }
            _ = await service.decompressAsync(archive, destinationFolderPath, password: password, encoding: nil)
        }
    }
}
