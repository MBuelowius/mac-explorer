// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

@MainActor
final class CompressSkippedItemsDialogViewModel {
    let items: [CompressSkippedItemViewModel]

    var description: String { "CompressSkippedItemsDialogText".getLocalizedFormatResource(items.count) }

    init(_ paths: [String]) {
        items = paths.map(CompressSkippedItemViewModel.init)
    }
}

// macOS: IImageService's async ItemIcon -> the dialog asks NSWorkspace for each path's icon, which is synchronous.
struct CompressSkippedItemViewModel {
    let sourcePath: String
    let displayName: String

    init(_ sourcePath: String) {
        self.sourcePath = sourcePath
        displayName = (sourcePath as NSString).lastPathComponent
    }
}
