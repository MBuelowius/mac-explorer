// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

final class FileSystemDialogConflictItemViewModel: BaseFileSystemDialogItemViewModel, IFileSystemDialogConflictItemViewModel {
    var destinationDisplayName: String?

    var customName: String? {
        didSet {
            guard customName != oldValue, let customName, let destinationPath else { return }
            destinationDisplayName = customName
            self.destinationPath = ((destinationPath as NSString).deletingLastPathComponent as NSString).appendingPathComponent(customName)
        }
    }

    var destinationPath: String?
    var isTextBoxVisible = false

    var destinationDirectoryDisplayName: String? {
        destinationPath.map { (($0 as NSString).deletingLastPathComponent as NSString).lastPathComponent }
    }

    var isConflict: Bool { conflictResolveOption != .none }

    var conflictResolveOption: FileNameConflictResolveOptionType = .none {
        didSet { if conflictResolveOption != oldValue { messenger?(FileSystemDialogOptionChangedMessage(value: self)) } }
    }

    init(sourcePath: String, destinationPath: String, conflictResolveOption: FileNameConflictResolveOptionType = .none) {
        self.destinationPath = destinationPath
        destinationDisplayName = (destinationPath as NSString).lastPathComponent
        self.conflictResolveOption = conflictResolveOption
        super.init(sourcePath: sourcePath)
    }
}
