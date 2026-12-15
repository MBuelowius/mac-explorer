// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Synchronization

enum GitStatusCenterOperationKind: String {
    case clone = "Clone"
    case fetch = "Fetch"
    case pull = "Pull"
    case push = "Push"
    case sync = "Sync"
    case checkout = "Checkout"
}

// Reports may arrive from the git process's reader thread; the card is created and completed on the main actor.
final class GitStatusCenterOperation: Sendable {
    private let operationKind: GitStatusCenterOperationKind
    private let operationTarget: String?
    private let repositoryPath: String
    private let progress: StatusCenterItemProgressModel
    private let lastReportedPercentage = Mutex(-1)
    private let totalItemsCount = Mutex<Int64>(0)
    @MainActor private let statusItem: StatusCenterItem
    @MainActor private let statusCenterViewModel: StatusCenterViewModel
    @MainActor private var isCompleted = false

    @MainActor
    init(_ operationKind: GitStatusCenterOperationKind, repositoryPath: String, canProvideProgress: Bool,
         operationTarget: String? = nil, cancel: (() -> Void)? = nil, in viewModel: StatusCenterViewModel) {
        self.operationKind = operationKind
        self.operationTarget = operationTarget
        self.repositoryPath = repositoryPath
        statusCenterViewModel = viewModel
        statusItem = StatusCenterHelper.addCard_GitOperation(
            viewModel, operationKind, repositoryPath: repositoryPath, .inProgress, canProvideProgress: canProvideProgress,
            operationTarget: operationTarget, cancel: cancel)
        progress = StatusCenterItemProgressModel(statusItem.progressEventSource, enumerationCompleted: true, status: .inProgress)
    }

    @MainActor var isCancellationRequested: Bool { statusItem.isCancellationRequested }

    func reportProgress(_ completed: Int64, _ total: Int64, currentItem: String? = nil, startPercentage: Double = 0,
                        endPercentage: Double = 100, reportTotalItems: Bool = false) {
        guard total > 0 else { return }
        if reportTotalItems {
            progress.itemsCount = total
            totalItemsCount.withLock { $0 = total }
        }
        let percentage = startPercentage + min(max(Double(completed) / Double(total), 0), 1) * (endPercentage - startPercentage)
        progress.fileName = currentItem
        progress.report(Double(updateReportedPercentage(percentage)))
    }

    @MainActor
    func complete(_ result: ReturnResult) {
        guard !isCompleted else { return }
        isCompleted = true
        statusCenterViewModel.removeItem(statusItem)
        _ = StatusCenterHelper.addCard_GitOperation(
            statusCenterViewModel, operationKind, repositoryPath: repositoryPath, result, operationTarget: operationTarget,
            itemsCount: totalItemsCount.withLock { $0 })
    }

    // Percentages never go back and stop at 99 until the operation completes.
    private func updateReportedPercentage(_ percentage: Double) -> Int {
        let new = min(max(Int(percentage), 0), 99)
        return lastReportedPercentage.withLock { current in
            if new > current { current = new }
            return current
        }
    }
}
