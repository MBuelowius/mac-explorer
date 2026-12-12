// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IStorageHistoryOperations: AnyObject {
    func undo(_ history: any IStorageHistory) async -> ReturnResult
    func redo(_ history: any IStorageHistory) async -> ReturnResult
}
