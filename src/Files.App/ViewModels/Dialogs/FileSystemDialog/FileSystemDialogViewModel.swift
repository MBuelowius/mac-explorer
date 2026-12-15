// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class FileSystemDialogViewModel: BaseDialogViewModel {
    private let generalSettings: any IGeneralSettingsService

    let items: [BaseFileSystemDialogItemViewModel]
    let fileSystemDialogMode: FileSystemDialogMode

    var aggregatedResolveOption: FileNameConflictResolveOptionType {
        didSet {
            guard aggregatedResolveOption != oldValue else { return }
            applyConflictOptionToAll(aggregatedResolveOption)
            propertyChanged.send("aggregatedResolveOption")
        }
    }

    var description: String?
    var deletePermanently = false
    var isDeletePermanentlyEnabled = false

    private init(_ fileSystemDialogMode: FileSystemDialogMode, _ items: [BaseFileSystemDialogItemViewModel],
                 generalSettings: any IGeneralSettingsService) {
        self.generalSettings = generalSettings
        self.fileSystemDialogMode = fileSystemDialogMode
        aggregatedResolveOption = generalSettings.conflictsResolveOption
        self.items = items
        super.init()
        for item in items {
            if let conflictItem = item as? FileSystemDialogConflictItemViewModel, conflictItem.isConflict {
                conflictItem.conflictResolveOption = aggregatedResolveOption
            }
            item.messenger = { [weak self] in self?.receive($0) }
        }
        secondaryButtonClickCommand = { [weak self] in self?.applyConflictOptionToAll(.skip) }
    }

    func isNameAvailableForItem(_ item: BaseFileSystemDialogItemViewModel, _ name: String) -> Bool {
        items.filter { $0.sourcePath != item.sourcePath }
            .compactMap { $0 as? FileSystemDialogConflictItemViewModel }
            .allSatisfy { $0.destinationDisplayName != name }
    }

    func applyConflictOptionToAll(_ option: FileNameConflictResolveOptionType) {
        guard !fileSystemDialogMode.isInDeleteMode, option != .none else { return }
        for case let conflictItem as FileSystemDialogConflictItemViewModel in items where conflictItem.conflictResolveOption != .none {
            conflictItem.conflictResolveOption = option
        }
        primaryButtonEnabled = true
    }

    func getItemsResult() -> [any IFileSystemDialogConflictItemViewModel] {
        items.compactMap { $0 as? FileSystemDialogConflictItemViewModel }
    }

    func receive(_ message: FileSystemDialogOptionChangedMessage) {
        guard message.value.conflictResolveOption != .none else { return }
        let itemsWithoutNone = items.compactMap { $0 as? FileSystemDialogConflictItemViewModel }.filter { $0.conflictResolveOption != .none }
        guard let first = itemsWithoutNone.first?.conflictResolveOption else { return }
        // If all items have the same resolve option, the aggregated option shows that choice
        aggregatedResolveOption = itemsWithoutNone.allSatisfy { $0.conflictResolveOption == first } ? first : .none
    }

    func saveConflictResolveOption() {
        if aggregatedResolveOption != .none, aggregatedResolveOption != generalSettings.conflictsResolveOption {
            generalSettings.conflictsResolveOption = aggregatedResolveOption
        }
    }

    static func getDialogViewModel(
        _ dialogMode: FileSystemDialogMode, deleteOption: (deletePermanently: Bool, isDeletePermanentlyEnabled: Bool),
        _ operationType: FilesystemOperationType, _ nonConflictingItems: [BaseFileSystemDialogItemViewModel],
        _ conflictingItems: [BaseFileSystemDialogItemViewModel],
        generalSettings: any IGeneralSettingsService = Ioc.default.getRequiredService(IGeneralSettingsService.self)
    ) -> FileSystemDialogViewModel {
        let totalCount = nonConflictingItems.count + conflictingItems.count
        let titleText: String, descriptionText: String, primaryButtonText: String
        var isInDeleteMode = false
        if dialogMode.conflictsExist {
            titleText = "ConflictingItemsDialogTitle".getLocalizedFormatResource(totalCount)
            descriptionText = nonConflictingItems.isEmpty
                ? "ConflictingItemsDialogSubtitleConflicts".getLocalizedFormatResource(conflictingItems.count)
                : "ConflictingItemsDialogSubtitleConflictsNonConflicts".getLocalizedFormatResource([conflictingItems.count, nonConflictingItems.count])
            primaryButtonText = "ConflictingItemsDialogPrimaryButtonText".getLocalizedResource()
        } else {
            switch operationType {
            case .copy:
                titleText = "CopyItemsDialogTitle".getLocalizedFormatResource(totalCount)
                descriptionText = "CopyItemsDialogSubtitle".getLocalizedFormatResource(totalCount)
                primaryButtonText = "Copy".getLocalizedResource()
            case .move:
                titleText = "MoveItemsDialogTitle".getLocalizedFormatResource(totalCount)
                descriptionText = "MoveItemsDialogSubtitle".getLocalizedFormatResource(totalCount)
                primaryButtonText = "MoveItemsDialogPrimaryButtonText".getLocalizedResource()
            case .delete:
                titleText = "DeleteItemsDialogTitle".getLocalizedFormatResource(totalCount)
                descriptionText = "DeleteItemsDialogSubtitle".getLocalizedFormatResource(totalCount)
                primaryButtonText = "Delete".getLocalizedResource()
                isInDeleteMode = true
            }
        }
        let viewModel = FileSystemDialogViewModel(
            FileSystemDialogMode(isInDeleteMode: isInDeleteMode, conflictsExist: !conflictingItems.isEmpty),
            conflictingItems + nonConflictingItems, generalSettings: generalSettings)
        viewModel.title = titleText
        viewModel.description = descriptionText
        viewModel.primaryButtonText = primaryButtonText
        viewModel.secondaryButtonText = "Cancel".getLocalizedResource()
        viewModel.deletePermanently = deleteOption.deletePermanently
        viewModel.isDeletePermanentlyEnabled = deleteOption.isDeletePermanentlyEnabled
        return viewModel
    }
}

struct FileSystemDialogMode {
    var isInDeleteMode = false
    var conflictsExist = false
}
