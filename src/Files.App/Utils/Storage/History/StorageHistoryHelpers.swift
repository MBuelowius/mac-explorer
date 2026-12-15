// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
final class StorageHistoryHelpers {
    private let operations: any IStorageHistoryOperations
    private let historyWrapper: StorageHistoryWrapper
    private static var inProgress = false

    init(storageHistoryOperations: any IStorageHistoryOperations, historyWrapper: StorageHistoryWrapper) {
        operations = storageHistoryOperations
        self.historyWrapper = historyWrapper
    }

    func canUndo() -> Bool { historyWrapper.canUndo() }
    func canRedo() -> Bool { historyWrapper.canRedo() }

    func tryUndo() async -> ReturnResult {
        guard !Self.inProgress else { return .inProgress }
        guard let history = historyWrapper.getCurrentHistory() else { return .cancelled }
        Self.inProgress = true
        defer { Self.inProgress = false }
        let result = await operations.undo(history)
        if result == .success && historyWrapper.getCurrentHistory() === history {
            historyWrapper.decreaseIndex()
        }
        return result
    }

    func tryRedo() async -> ReturnResult {
        guard !Self.inProgress else { return .inProgress }
        guard historyWrapper.canRedo() else { return .cancelled }
        historyWrapper.increaseIndex()
        guard let history = historyWrapper.getCurrentHistory() else { return .cancelled }
        Self.inProgress = true
        defer { Self.inProgress = false }
        let result = await operations.redo(history)
        if result != .success && historyWrapper.getCurrentHistory() === history {
            historyWrapper.decreaseIndex()
        }
        return result
    }
}
