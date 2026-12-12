// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IDialogService: AnyObject {
    func confirmAsync(title: String, message: String) async throws -> Bool
    func showAddItemDialog(_ page: any IShellPage) async throws
    func showBulkRenameDialog(_ items: [ListedItem], in page: any IShellPage) async throws
    func showCloneRepoDialog(_ repositoryURL: String, in page: any IShellPage) async throws
}
