// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesLiveActivity

@MainActor
final class StatusCenterViewModel {
    let changed = PassthroughSubject<Void, Never>()
    let newItemAdded = PassthroughSubject<StatusCenterItem, Never>()
    private(set) var statusCenterItems: [StatusCenterItem] = []
    private(set) var averageOperationProgressValue = 0
    private(set) var showProgressRing = false
    private let dockTile: NSDockTile?
    private let operationCompleted: (ReturnResult, Duration) -> Void
    private var dockProgress: NSProgressIndicator?

    // The Dock tile is injected so tests leave the running app's tile alone.
    init(dockTile: NSDockTile? = nil, operationCompleted: @escaping (ReturnResult, Duration) -> Void = { _, _ in }) {
        self.dockTile = dockTile
        self.operationCompleted = operationCompleted
    }

    func notifyOperationCompletion(_ result: ReturnResult, elapsed: Duration) {
        operationCompleted(result, elapsed)
    }

    var inProgressItemCount: Int { statusCenterItems.count(where: \.isInProgress) }

    var fileActivityState: FileOperationActivityState? {
        let operations = statusCenterItems.filter {
            $0.isInProgress && !$0.isCancellationRequested && [.copy, .move, .compressed, .extract].contains($0.operation)
        }
        guard !operations.isEmpty else { return nil }
        let percent = operations.allSatisfy {
            !$0.isDiscovering && !$0.isIndeterminateProgress && ($0.totalSize > 0 || $0.totalItemsCount > 0)
        } ? operations.reduce(0) { $0 + min(max($1.progressPercentage, 0), 100) } / operations.count : nil
        return FileOperationActivityState(count: operations.count, percent: percent)
    }

    var hasAnyItemInProgress: Bool {
        let any = inProgressItemCount > 0
        if any { showProgressRing = true }
        return any
    }

    var hasAnyItem: Bool { !statusCenterItems.isEmpty }

    // 0 all successful, 1 in progress, 2 in progress with an error, 3 completed with an error.
    var infoBadgeState: Int {
        let anyFailure = statusCenterItems.contains {
            $0.fileSystemOperationReturnResult != .inProgress && $0.fileSystemOperationReturnResult != .success
        }
        switch (anyFailure, hasAnyItemInProgress) {
        case (false, false): return 0
        case (false, true): return 1
        case (true, true): return 2
        case (true, false): return 3
        }
    }

    var infoBadgeValue: Int { inProgressItemCount > 0 ? inProgressItemCount : -1 }

    func onStatusCenterFlyoutOpened() {
        showProgressRing = hasAnyItemInProgress || infoBadgeState == 3
        changed.send()
    }

    @discardableResult
    func addItem(headerResource: String, subHeaderResource: String, status: ReturnResult, operation: FileOperationType,
                 source: [String]?, destination: [String]?, canProvideProgress: Bool = true, itemsCount: Int64 = 0,
                 totalSize: Int64 = 0, cancelOperation: (() -> Void)? = nil) -> StatusCenterItem {
        let banner = StatusCenterItem(
            headerResource: headerResource, subHeaderResource: subHeaderResource, status: status, operation: operation,
            source: source, destination: destination, canProvideProgress: canProvideProgress, itemsCount: itemsCount,
            totalSize: totalSize, cancelOperation: cancelOperation)
        banner.viewModel = self
        statusCenterItems.insert(banner, at: 0)
        newItemAdded.send(banner)
        notifyChanges()
        return banner
    }

    @discardableResult
    func removeItem(_ card: StatusCenterItem) -> Bool {
        guard let index = statusCenterItems.firstIndex(where: { $0 === card }) else { return false }
        statusCenterItems.remove(at: index)
        notifyChanges()
        return true
    }

    func removeAllCompletedItems() {
        statusCenterItems.removeAll { !$0.isInProgress }
        notifyChanges()
    }

    func notifyChanges() {
        updateAverageProgressValue()
        updateTaskbarProgress()
        changed.send()
    }

    func updateAverageProgressValue() {
        let items = statusCenterItems.filter(\.isInProgress)
        averageOperationProgressValue = items.isEmpty ? 0 : items.reduce(0) { $0 + $1.progressPercentage } / items.count
    }

    // macOS: the Windows taskbar progress (ITaskbarList3) -> a progress bar drawn over the app icon in the Dock tile.
    private func updateTaskbarProgress() {
        guard let dockTile else { return }
        if hasAnyItemInProgress {
            if dockProgress == nil {
                let size = dockTile.size
                let content = NSImageView(frame: NSRect(origin: .zero, size: size))
                content.image = NSApp.applicationIconImage
                let bar = NSProgressIndicator(frame: NSRect(x: size.width * 0.1, y: size.height * 0.06,
                                                            width: size.width * 0.8, height: 16))
                bar.style = .bar
                bar.isIndeterminate = false
                bar.minValue = 0
                bar.maxValue = 100
                content.addSubview(bar)
                dockTile.contentView = content
                dockProgress = bar
            }
            dockProgress?.doubleValue = Double(min(max(averageOperationProgressValue, 0), 100))
        } else if dockProgress != nil {
            dockTile.contentView = nil
            dockProgress = nil
        }
        dockTile.display()
    }
}
