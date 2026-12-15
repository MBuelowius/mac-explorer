// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import FilesLiveActivity
import Synchronization
import Testing
@testable import FilesApp

@MainActor
struct StatusCenterTests {
    @Test func progressModelMeasuresSpeedOnEverySampledReport() {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        let clock = Mutex(start)
        let reports = Mutex<[StatusCenterItemProgressModel.Snapshot]>([])
        let progress = StatusCenterItemProgressModel({ snapshot in reports.withLock { $0.append(snapshot) } },
                                                     status: .inProgress, now: { clock.withLock { $0 } })
        progress.totalSize = 2000
        clock.withLock { $0 = start + 0.2 }
        progress.setProcessedSize(200)
        progress.report()
        clock.withLock { $0 = start + 1.2 }
        progress.setProcessedSize(1200)
        progress.report()
        #expect(progress.current.processingSizeSpeed == 1000)
        clock.withLock { $0 = start + 1.25 }
        progress.report()
        #expect(reports.withLock { $0.count } == 2, "a report inside the 100 ms sample interval is held back")

        progress.itemsCount = 1
        progress.addProcessedItemsCount(1)
        progress.setProcessedSize(2000)
        progress.enumerationCompleted = true
        progress.report()
        #expect(progress.current.status == .success)
        #expect(reports.withLock { $0.last?.status } == .success, "a changed enumeration state is reported at once")
    }

    @Test func viewModelAggregatesProgressAndBadgeState() {
        let viewModel = StatusCenterViewModel()
        let first = StatusCenterHelper.addCard_Copy(viewModel, .inProgress, source: ["/a/x"], destination: ["/b/x"], cancel: {})
        let second = StatusCenterHelper.addCard_Move(viewModel, .inProgress, source: ["/a/y"], destination: ["/b/y"])
        first.progressPercentage = 20
        second.progressPercentage = 60
        viewModel.notifyChanges()
        #expect(viewModel.averageOperationProgressValue == 40)
        #expect(viewModel.infoBadgeValue == 2)
        #expect(viewModel.infoBadgeState == 1)
        #expect(first.isCancelable && !second.isCancelable)

        let failed = StatusCenterHelper.addCard_Delete(viewModel, .failed, source: ["/a/z"], itemsCount: 3)
        #expect(viewModel.infoBadgeState == 2)
        #expect(failed.header == "Error deleting 3 items from \"a\"")
        viewModel.removeItem(first)
        viewModel.removeItem(second)
        #expect(viewModel.infoBadgeState == 3)
        viewModel.removeAllCompletedItems()
        #expect(!viewModel.hasAnyItem)
    }

    @Test func activitySharesOnlyProgressForEligibleOperations() throws {
        let viewModel = StatusCenterViewModel()
        _ = StatusCenterHelper.addCard_Delete(viewModel, .inProgress, source: ["/private/deleted"])
        #expect(viewModel.fileActivityState == nil)

        let copy = StatusCenterHelper.addCard_Copy(viewModel, .inProgress, source: ["/private/source"],
                                                  destination: ["/private/destination"], cancel: {})
        #expect(viewModel.fileActivityState == .init(count: 1, percent: nil))
        var snapshot = StatusCenterItemProgressModel.Snapshot(startTime: .now)
        snapshot.enumerationCompleted = true
        snapshot.totalSize = 100
        snapshot.processedSize = 50
        copy.reportProgress(snapshot)

        let archive = StatusCenterHelper.addCard_Compress(viewModel, source: ["/private/archive"],
                                                         destination: ["/private/archive.zip"], .inProgress)
        #expect(viewModel.fileActivityState == .init(count: 2, percent: nil))
        archive.reportProgress(snapshot)
        let state = try #require(viewModel.fileActivityState)
        #expect(state == .init(count: 2, percent: 50))
        let encoded = try JSONEncoder().encode(state)
        let keys = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Int])
        #expect(keys == ["count": 2, "percent": 50])

        copy.executeCancelCommand()
        viewModel.removeItem(archive)
        #expect(viewModel.fileActivityState == nil)
    }

    @Test func copyReportsDiscoveredItemsAndEndsWithACompleteCard() async throws {
        let root = FileManager.default.temporaryDirectory.appending(component: "mx-sc-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appending(path: "Source/Sub"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: "Target"), withIntermediateDirectories: true)
        try Data(count: 4096).write(to: root.appending(path: "Source/a.bin"))
        try Data(count: 10).write(to: root.appending(path: "Source/Sub/b.bin"))
        let viewModel = StatusCenterViewModel()
        let helpers = FilesystemHelpers(trash: StorageTrashBinService(directory: root.appending(path: "settings")), statusCenter: viewModel)

        try await helpers.copyItemsAsync([root.appending(path: "Source").path], [root.appending(path: "Target/Source").path])
        let card = try #require(viewModel.statusCenterItems.first)
        #expect(viewModel.statusCenterItems.count == 1)
        #expect(card.itemKind == .successful)
        #expect(card.totalItemsCount == 4)
        #expect(card.header == "Copied 4 items to \"Target\"")
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "Target/Source/Sub/b.bin").path))
    }

    @Test func cancelingACardCancelsItsOperation() async throws {
        let viewModel = StatusCenterViewModel()
        let run = Task {
            try await StatusCenterHelper.runOperation(viewModel, {
                StatusCenterHelper.addCard_Recycle($0, $1, source: ["/a/x"], itemsCount: $2, totalSize: $3, cancel: $4)
            }) { _ in try await Task.sleep(for: .seconds(30)) }
        }
        while viewModel.statusCenterItems.isEmpty { await Task.yield() }
        viewModel.statusCenterItems[0].executeCancelCommand()
        #expect(try await run.value == .cancelled)
        #expect(viewModel.statusCenterItems.map(\.itemKind) == [.canceled])
    }

    @Test func notificationsRequireALongBackgroundOperationAndAResult() {
        #expect(AppToastNotificationHelper.shouldNotify(.success, elapsed: .seconds(10), appIsActive: false))
        #expect(AppToastNotificationHelper.shouldNotify(.failed, elapsed: .seconds(12), appIsActive: false))
        #expect(!AppToastNotificationHelper.shouldNotify(.success, elapsed: .seconds(9), appIsActive: false))
        #expect(!AppToastNotificationHelper.shouldNotify(.success, elapsed: .seconds(10), appIsActive: true))
        #expect(!AppToastNotificationHelper.shouldNotify(.cancelled, elapsed: .seconds(20), appIsActive: false))
    }
}
