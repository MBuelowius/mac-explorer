// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
final class StorageHistoryWrapper {
    private var index = -1
    private var histories: [any IStorageHistory] = []

    func canRedo() -> Bool { index + 1 < histories.count }
    func canUndo() -> Bool { index >= 0 }

    func getCurrentHistory() -> (any IStorageHistory)? {
        histories.indices.contains(index) ? histories[index] : nil
    }

    func addHistory(_ history: (any IStorageHistory)?) {
        guard let history else { return }
        histories.removeSubrange((index + 1)..<histories.endIndex)
        histories.append(history)
        index += 1
    }

    func record(_ operation: FileOperationType, source: [any IStorageItemWithPath], destination: [any IStorageItemWithPath]? = nil) {
        addHistory(StorageHistory(operation, source: source, destination: destination))
    }

    func removeHistory(_ history: any IStorageHistory) {
        guard let position = histories.firstIndex(where: { $0 === history }) else { return }
        histories.remove(at: position)
        if position <= index { index -= 1 }
    }

    func modifyCurrentHistory(_ history: any IStorageHistory) { getCurrentHistory()?.modify(history) }
    func increaseIndex() { if canRedo() { index += 1 } }
    func decreaseIndex() { if canUndo() { index -= 1 } }
}
