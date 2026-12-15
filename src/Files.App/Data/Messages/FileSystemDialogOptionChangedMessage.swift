// Copyright (c) Files Community
// Licensed under the MIT License.

// macOS: CommunityToolkit's ValueChangedMessage -> a value passed to the item's messenger closure.
@MainActor
struct FileSystemDialogOptionChangedMessage {
    let value: FileSystemDialogConflictItemViewModel
}
