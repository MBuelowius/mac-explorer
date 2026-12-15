// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class StorageHistoryOperations: IStorageHistoryOperations {
    private let trash: any IStorageTrashBinService

    init(trash: any IStorageTrashBinService) {
        self.trash = trash
    }

    func undo(_ history: any IStorageHistory) async -> ReturnResult {
        do {
            switch history.operationType {
            case .createNew:
                guard confirmDelete(history.source.count) else { return .cancelled }
                var recycled: [any IStorageItemWithPath] = []
                for item in history.source {
                    let result = try await trash.trashItemAsync(at: URL(fileURLWithPath: item.path))
                    recycled.append(StorageHelpers.fromPathAndType(result.path, item.itemType))
                }
                history.modify(.createNew, source: history.source, destination: recycled)
            case .copy:
                let copiedItems = history.destination ?? []
                guard confirmDelete(copiedItems.count) else { return .cancelled }
                for item in copiedItems { _ = try await trash.trashItemAsync(at: URL(fileURLWithPath: item.path)) }
            case .move:
                let restored = try await FilesystemOperations.moveItemsAsync(history.destination?.map(\.path) ?? [], history.source.map(\.path))
                history.modify(.move, source: restored.map { StorageHelpers.fromPathAndType($0, nil) }, destination: history.destination)
            case .rename:
                let restored = try await FilesystemOperations.moveItemsAsync(history.destination?.map(\.path) ?? [], history.source.map(\.path))
                history.modify(.rename, source: restored.map { StorageHelpers.fromPathAndType($0, nil) }, destination: history.destination)
            case .recycle:
                for item in history.destination ?? [] { try await trash.restoreTrashAsync(at: URL(fileURLWithPath: item.path)) }
            case .restore:
                var recycled: [any IStorageItemWithPath] = []
                for item in history.destination ?? [] {
                    let result = try await trash.trashItemAsync(at: URL(fileURLWithPath: item.path))
                    recycled.append(StorageHelpers.fromPathAndType(result.path, item.itemType))
                }
                history.modify(.restore, source: recycled, destination: history.destination)
            case .delete:
                return .success
            default:
                return .success
            }
            return .success
        } catch { return .failed }
    }

    func redo(_ history: any IStorageHistory) async -> ReturnResult {
        do {
            switch history.operationType {
            case .copy:
                let copied = try await FilesystemOperations.copyItemsAsync(history.source.map(\.path), history.destination?.map(\.path) ?? [])
                history.modify(.copy, source: history.source, destination: copied.map { StorageHelpers.fromPathAndType($0, nil) })
            case .move:
                let moved = try await FilesystemOperations.moveItemsAsync(history.source.map(\.path), history.destination?.map(\.path) ?? [])
                history.modify(.move, source: history.source, destination: moved.map { StorageHelpers.fromPathAndType($0, nil) })
            case .rename:
                let renamed = try await FilesystemOperations.moveItemsAsync(history.source.map(\.path), history.destination?.map(\.path) ?? [])
                history.modify(.rename, source: history.source, destination: renamed.map { StorageHelpers.fromPathAndType($0, nil) })
            case .recycle:
                var recycled: [any IStorageItemWithPath] = []
                for item in history.source {
                    let result = try await trash.trashItemAsync(at: URL(fileURLWithPath: item.path))
                    recycled.append(StorageHelpers.fromPathAndType(result.path, item.itemType))
                }
                history.modify(.recycle, source: history.source, destination: recycled)
            case .restore:
                for item in history.source { try await trash.restoreTrashAsync(at: URL(fileURLWithPath: item.path)) }
            case .createNew:
                for item in history.destination ?? [] { try await trash.restoreTrashAsync(at: URL(fileURLWithPath: item.path)) }
            case .delete:
                return .success
            default:
                return .success
            }
            return .success
        } catch { return .failed }
    }

    private func confirmDelete(_ count: Int) -> Bool {
        let alert = NSAlert()
        alert.messageText = "DeleteItemsDialogTitle".getLocalizedFormatResource(count)
        alert.informativeText = "DeleteItemsDialogSubtitle".getLocalizedFormatResource(count)
        alert.addButton(withTitle: "Delete".getLocalizedResource())
        alert.addButton(withTitle: "Cancel".getLocalizedResource())
        alert.buttons[0].hasDestructiveAction = true
        return alert.runModal() == .alertFirstButtonReturn
    }
}
