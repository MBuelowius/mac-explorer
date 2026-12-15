// Licensed under the MIT License.

@preconcurrency import ActivityKit
import AppKit
import Combine
import FilesLiveActivity
import FilesShared

@available(macOS 27.3, *)
@MainActor
final class FileOperationsLiveActivity {
    private let statusCenter: StatusCenterViewModel
    private var changes: AnyCancellable?
    private var updates: Task<Void, Never>?
    private var activity: Activity<FileOperationActivity>?
    private var didRequest = false
    private var isStopping = false

    init(statusCenter: StatusCenterViewModel) {
        self.statusCenter = statusCenter
        let previousActivities = Activity<FileOperationActivity>.activities
        Task {
            for previous in previousActivities {
                await previous.end(nil, dismissalPolicy: .immediate)
            }
        }
        changes = statusCenter.changed.sink { [weak self] _ in self?.startUpdatesIfNeeded() }
    }

    var hasActivity: Bool { activity != nil }

    func appWillResignActive() {
        // ActivityKit requires a foreground request. Start before the user switches away.
        if let state = statusCenter.fileActivityState { request(state) }
    }

    func stop() async {
        isStopping = true
        updates?.cancel()
        await updates?.value
        if let activity { await activity.end(nil, dismissalPolicy: .immediate) }
        activity = nil
    }

    private func startUpdatesIfNeeded() {
        guard !isStopping, updates == nil, statusCenter.fileActivityState != nil else { return }
        updates = Task { [weak self] in await self?.updateUntilFinished() }
    }

    private func updateUntilFinished() async {
        let start = ContinuousClock.now
        defer {
            didRequest = false
            updates = nil
            startUpdatesIfNeeded()
        }
        while !Task.isCancelled, let state = statusCenter.fileActivityState {
            if NSApp.isActive, start.duration(to: .now) >= .seconds(10) { request(state) }
            if let activity, activity.activityState == .active, activity.content.state != state {
                await activity.update(.init(state: state, staleDate: nil))
            }
            do { try await Task.sleep(for: .seconds(1)) }
            catch { break }
        }
        if let activity { await activity.end(nil, dismissalPolicy: .immediate) }
        activity = nil
    }

    private func request(_ state: FileOperationActivityState) {
        guard !isStopping, !didRequest, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        didRequest = true
        do {
            activity = try Activity.request(attributes: FileOperationActivity(), content: .init(state: state, staleDate: nil))
        } catch {
            FileLoggerProvider().createLogger("LiveActivity").debug("Could not start the file operation Live Activity")
        }
    }
}
