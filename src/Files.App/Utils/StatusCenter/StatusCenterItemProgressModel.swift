// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Synchronization

// Every operation thread that shares one instance updates the same card, as with upstream's shared IProgress<T>.
// macOS: upstream's INotifyPropertyChanged dirty tracking and Interlocked counters -> one Mutex around the state; each
// sampled report hands the card an immutable Snapshot on the main queue.
final class StatusCenterItemProgressModel: Sendable {
    struct Snapshot: Sendable {
        var status: FileSystemStatusCode?
        var enumerationCompleted = false
        var fileName: String?
        var totalSize: Int64 = 0
        var processedSize: Int64 = 0
        var itemsCount: Int64 = 0
        var processedItemsCount: Int64 = 0
        var processingSizeSpeed = 0.0
        var processingItemsCountSpeed = 0.0
        var startTime: Date
        var completedTime: Date?
        // Only used when a detailed count isn't available; set it through report(_:).
        var percentage: Double?
    }

    private struct State {
        var snapshot: Snapshot
        var sampler: IntervalSampler
        var speedSampler: IntervalSampler
        var criticalReport = false
        var previousProcessedSize: Int64 = 0
        var previousProcessedItemsCount: Int64 = 0
        var previousReportTime: Date
    }

    private let progress: (@Sendable (Snapshot) -> Void)?
    private let now: @Sendable () -> Date
    private let state: Mutex<State>

    init(_ progress: (@Sendable (Snapshot) -> Void)?, enumerationCompleted: Bool = false, status: FileSystemStatusCode? = nil,
         itemsCount: Int64 = 0, samplerInterval: Int = 100, now: @escaping @Sendable () -> Date = Date.init) {
        self.progress = progress
        self.now = now
        let start = now()
        var snapshot = Snapshot(startTime: start)
        snapshot.enumerationCompleted = enumerationCompleted
        snapshot.status = status
        snapshot.itemsCount = itemsCount
        state = Mutex(State(
            snapshot: snapshot,
            sampler: IntervalSampler(milliseconds: samplerInterval, now: start),
            speedSampler: IntervalSampler(milliseconds: samplerInterval, now: start),
            previousReportTime: start - 1
        ))
    }

    var current: Snapshot { state.withLock { $0.snapshot } }

    var status: FileSystemStatusCode? {
        get { current.status }
        set { update(critical: true) { $0.status = newValue } }
    }

    var enumerationCompleted: Bool {
        get { current.enumerationCompleted }
        set { update(critical: true) { $0.enumerationCompleted = newValue } }
    }

    var fileName: String? {
        get { current.fileName }
        set { update { $0.fileName = newValue } }
    }

    var totalSize: Int64 {
        get { current.totalSize }
        set { update { $0.totalSize = newValue } }
    }

    var itemsCount: Int64 {
        get { current.itemsCount }
        set { update { $0.itemsCount = newValue } }
    }

    func addProcessedItemsCount(_ value: Int64) {
        update { $0.processedItemsCount += value }
    }

    func setProcessedSize(_ value: Int64) {
        update { $0.processedSize = value }
    }

    // Upstream raises a critical report when the status or the enumeration state changes, so those always reach the card.
    private func update(critical: Bool = false, _ body: (inout Snapshot) -> Void) {
        state.withLock { state in
            let before = (state.snapshot.status, state.snapshot.enumerationCompleted)
            body(&state.snapshot)
            if critical && before != (state.snapshot.status, state.snapshot.enumerationCompleted) { state.criticalReport = true }
        }
    }

    func report(_ percentage: Double? = nil) {
        let now = now()
        let snapshot: Snapshot? = state.withLock { state in
            var snapshot = state.snapshot
            let isDone = snapshot.enumerationCompleted && snapshot.processedItemsCount == snapshot.itemsCount
                && snapshot.processedSize == snapshot.totalSize && snapshot.totalSize != 0
            if (isDone || percentage.map { abs($0 - 100) <= .ulpOfOne } == true)
                && (snapshot.status == .inProgress || snapshot.status == nil) {
                snapshot.status = .success
            }
            if snapshot.status == .success { snapshot.completedTime = now }
            if let percentage, snapshot.percentage != percentage {
                snapshot.processedSize = Int64(Double(snapshot.totalSize) * percentage / 100)
                snapshot.percentage = percentage
            }
            // Upstream samples speed only when a percentage is reported, which leaves byte and item counted operations
            // at 0/s; here every sampled report measures it.
            if state.speedSampler.checkNow(now) {
                let elapsed = now.timeIntervalSince(state.previousReportTime)
                snapshot.processingSizeSpeed = Double(snapshot.processedSize - state.previousProcessedSize) / elapsed
                snapshot.processingItemsCountSpeed = Double(snapshot.processedItemsCount - state.previousProcessedItemsCount) / elapsed
                state.previousReportTime = now
                state.previousProcessedSize = snapshot.processedSize
                state.previousProcessedItemsCount = snapshot.processedItemsCount
            }
            state.snapshot = snapshot
            guard state.criticalReport || state.sampler.checkNow(now) else { return nil }
            state.criticalReport = false
            return snapshot
        }
        if let snapshot { progress?(snapshot) }
    }
}
