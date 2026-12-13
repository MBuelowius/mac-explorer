// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol UIFilesystemHelpers: AnyObject {
    func createFileFromDialogResultTypeAsync(_ type: AddItemDialogItemType, in page: any IShellPage) async throws
    func createFolderWithSelectionAsync(_ items: [ListedItem], in page: any IShellPage) async throws
    func pasteItemAsync(_ path: String, in page: any IShellPage) async throws
}

// ponytail: shortcuts (macOS aliases) and flatten are not ported; nothing registers this, so their actions stay disabled.
// Implement these on FilesystemHelpers and register it for this protocol when that milestone lands.
@MainActor
protocol UIFilesystemShortcutHelpers: AnyObject {
    func createShortcutAsync(_ items: [ListedItem], in page: any IShellPage) async throws
    func createShortcutFromDialogAsync(in page: any IShellPage) async throws
    func flattenFolderAsync(_ path: String, in page: any IShellPage) async throws
    func pasteItemAsShortcutAsync(_ path: String, in page: any IShellPage) async throws
}
