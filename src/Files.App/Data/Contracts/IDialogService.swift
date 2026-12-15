// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IDialogService: AnyObject {
    func getDialog<ViewModel: AnyObject>(_ viewModel: ViewModel) -> any IDialog
    func showDialogAsync<ViewModel: AnyObject>(_ viewModel: ViewModel) async -> DialogResult

    // macOS: upstream's recycle bin actions build this Yes/Cancel ContentDialog inline.
    func confirmAsync(title: String, message: String) async throws -> Bool
    func showAddItemDialog(_ page: any IShellPage) async throws
    func showBulkRenameDialog(_ items: [ListedItem], in page: any IShellPage) async throws
    func showCloneRepoDialog(_ repositoryURL: String, in page: any IShellPage) async throws
}
