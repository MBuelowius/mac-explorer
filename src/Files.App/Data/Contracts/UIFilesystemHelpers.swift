// Copyright (c) Files Community
// Licensed under the MIT License.

import FilesShared

@MainActor
protocol UIFilesystemHelpers: AnyObject {
    func createFileFromDialogResultTypeAsync(_ itemType: AddItemDialogItemType, _ itemInfo: ShellNewEntry?, in page: any IShellPage) async throws
    func createFolderWithSelectionAsync(_ items: [ListedItem], in page: any IShellPage) async throws
    func pasteItemAsync(_ path: String, in page: any IShellPage) async throws
}

@MainActor
protocol UIFilesystemShortcutHelpers: AnyObject {
    func createShortcutAsync(_ items: [ListedItem], in page: any IShellPage) async throws
    func createShortcutFromDialogAsync(in page: any IShellPage) async throws
    func pasteItemAsShortcutAsync(_ path: String, in page: any IShellPage) async throws
}

// ponytail: flatten is not ported; nothing registers this, so its action stays disabled.
@MainActor
protocol UIFilesystemFlattenHelpers: AnyObject {
    func flattenFolderAsync(_ path: String, in page: any IShellPage) async throws
}
