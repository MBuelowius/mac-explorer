// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IFileSystemDialogConflictItemViewModel: AnyObject {
    var sourcePath: String? { get }
    var destinationPath: String? { get }
    var customName: String? { get }
    var conflictResolveOption: FileNameConflictResolveOptionType { get }
}
