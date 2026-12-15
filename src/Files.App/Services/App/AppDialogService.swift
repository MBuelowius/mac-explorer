// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class DialogService: IDialogService {
    private let dialogs: [ObjectIdentifier: (AnyObject) -> any IDialog]

    init() {
        func entry<ViewModel: AnyObject>(_ make: @escaping (ViewModel) -> any IDialog) -> (ObjectIdentifier, (AnyObject) -> any IDialog) {
            // The table is keyed by the view model's type, so the cast cannot fail.
            (ObjectIdentifier(ViewModel.self), { make($0 as! ViewModel) })
        }
        dialogs = Dictionary(uniqueKeysWithValues: [
            entry(ElevateConfirmDialog.init),
            entry(FilesystemOperationDialog.init),
            entry(CompressSkippedItemsDialog.init),
            entry(DecompressArchiveDialog.init),
            entry(FileTooLargeDialog.init)
        ])
    }

    func getDialog<ViewModel: AnyObject>(_ viewModel: ViewModel) -> any IDialog {
        guard let initializer = dialogs[ObjectIdentifier(ViewModel.self)] else {
            preconditionFailure("\(ViewModel.self) does not have an appropriate dialog associated with it.")
        }
        return initializer(viewModel)
    }

    func showDialogAsync<ViewModel: AnyObject>(_ viewModel: ViewModel) async -> DialogResult {
        await getDialog(viewModel).showAsync()
    }

    func confirmAsync(title: String, message: String) async throws -> Bool {
        await DialogDisplayHelper.showDialogAsync(title, message, primaryText: "Yes".getLocalizedResource(),
                                                  secondaryText: "Cancel".getLocalizedResource())
    }

    func showAddItemDialog(_ page: any IShellPage) async throws {
        throw CommandServiceUnavailable(service: "AddItemDialog")
    }

    func showBulkRenameDialog(_ items: [ListedItem], in page: any IShellPage) async throws {
        throw CommandServiceUnavailable(service: "BulkRenameDialog")
    }

    // The Git worker ports CloneRepoDialog and extends this service with it.
    func showCloneRepoDialog(_ repositoryURL: String, in page: any IShellPage) async throws {
        throw CommandServiceUnavailable(service: "CloneRepoDialog")
    }
}
