// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
class BaseFileSystemDialogItemViewModel {
    // macOS: IMessenger -> the dialog view model's receive function.
    var messenger: ((FileSystemDialogOptionChangedMessage) -> Void)?

    var sourcePath: String? {
        didSet { if sourcePath != oldValue { displayName = sourcePath.map { ($0 as NSString).lastPathComponent } } }
    }

    var displayName: String?
    var itemIcon: NSImage?

    var sourceDirectoryDisplayName: String? {
        sourcePath.map { (($0 as NSString).deletingLastPathComponent as NSString).lastPathComponent }
    }

    init(sourcePath: String? = nil, displayName: String? = nil) {
        self.sourcePath = sourcePath
        self.displayName = displayName ?? sourcePath.map { ($0 as NSString).lastPathComponent }
    }
}
