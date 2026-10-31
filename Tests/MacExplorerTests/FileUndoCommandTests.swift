import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

private enum FileUndoSheetWaitError: Error { case deadline, cleanedUp }

@MainActor
private final class FileUndoSheetCompletion {
    private var completed = false
    private var pending: (CheckedContinuation<Void, Error>, DispatchWorkItem)?

    func signal() {
        completed = true
        guard let (continuation, deadline) = pending else { return }
        pending = nil
        deadline.cancel()
        continuation.resume()
    }

    func wait() async throws {
        try Task.checkCancellation()
        if completed { return }
        try await withCheckedThrowingContinuation { continuation in
            precondition(pending == nil)
            let deadline = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.finish(throwing: .deadline) }
            }
            pending = (continuation, deadline)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: deadline)
        }
    }

    func finish(throwing error: FileUndoSheetWaitError = .cleanedUp) {
        guard let (continuation, deadline) = pending else { return }
        pending = nil
        deadline.cancel()
        continuation.resume(throwing: error)
    }
}

private actor FileUndoBarrier {
    private var actions: [UndoAction] = []
    private var pending: CheckedContinuation<FileUndoReport, Never>?
    private var entered: CheckedContinuation<Void, Never>?

    func report(_ actions: [UndoAction]) async -> FileUndoReport {
        self.actions = actions
        return await withCheckedContinuation { continuation in
            pending = continuation
            entered?.resume()
            entered = nil
        }
    }

    func waitUntilEntered() async {
        if pending != nil { return }
        await withCheckedContinuation { entered = $0 }
    }

    func finish(completed: [Int] = [], uncertain: Int? = nil, unstarted: [Int] = [],
                phase: FileUndoReport.RejectionPhase? = nil, error: (any Error)? = nil) {
        pending?.resume(returning: FileUndoReport(originalActions: actions,
            completedOriginalIndices: completed, failedOrUncertainOriginalIndex: uncertain,
            unstartedOriginalIndices: unstarted, rejectionPhase: phase, originalError: error))
        pending = nil
    }
}

extension AppKitWindowTests {
@Suite(.enabled(if: ProcessInfo.processInfo.environment["MAC_EXPLORER_APPKIT_TEST_HOST"] == "1",
               "Requires the hosted AppKit runner; authored UI-state checks only")) @MainActor
struct FileUndoCommandTests {
    @MainActor
    private final class Fixture {
        let barrier = FileUndoBarrier()
        let root: URL
        let application: ExplorerApp
        let defaults: UserDefaults
        let pasteboard: NSPasteboard
        let suite = "FileUndoCommand-\(UUID().uuidString)"
        let previousDelegate: (any NSApplicationDelegate)?
        let preferences: [(String, Any?)]
        var windows: [ExplorerWindow] = []
        var deliveries: [(UUID, FileUndoSessionReport)] = []

        init() throws {
            root = try AppKitWindowTests.temporaryRoot(suite)
            defaults = try #require(UserDefaults(suiteName: suite))
            let isolated: [String: Any] = [
                "tabs": Data(), "favorites": [String](), "recent": [String](), "recentFolders": [String](),
                "tagNames": [String](), "tagColors": [String: Int](),
                "home.widgets.hidden": ["Quick Access", "Cloud Drives", "Locations", "Recent Folders", "Devices and Drives", "Recent Files"],
                "home.widgets.order": [String](), "sidebar.sections.hidden": ["Useful Locations", "Cloud Drives", "Locations", "Tags"],
                "sidebar.sections.order": [String](), "adaptiveLayout": false, "adaptiveFolderLayouts": [String: Bool](),
                "rememberFolderLayout": false, "folderLayouts": [String: [String: Any]](), "folderBackgrounds": [String: Data](),
                "explorerIconSize": 48, "explorerTextSize": 13, "compactRows": false,
                "defaultViewMode": "details", "defaultIconGrouping": "none", "defaultGroupDateUnit": "year",
                "defaultSortField": "name", "defaultSortAscending": true, "showHiddenFiles": false, "foldersFirst": true,
                "showPreviewPane": false, "showSidebar": false, "showDetailsPane": false, "alwaysOpenDualPane": false,
                "hideExtensions": false, "column.git": false, "fileCommandOrder": [String](), "hiddenFileCommandIDs": [String](),
                "hiddenFileCommands": [String](), "fileCommandPresentation": [String: [String: Bool]](),
                "automaticallyFitsDetailsColumns": false
            ]
            previousDelegate = NSApplication.shared.delegate
            preferences = isolated.keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
            for (key, value) in isolated {
                UserDefaults.standard.set(value, forKey: key)
                defaults.set(value, forKey: key)
            }
            pasteboard = NSPasteboard.withUniqueName()
            let barrier = barrier
            application = ExplorerApp(operations: FileOperations(), pasteboard: pasteboard,
                reportFileUndo: { await barrier.report($0) })
            NSApp.delegate = application
        }

        func window(companion: Bool = false) -> ExplorerWindow {
            let empty: DirectoryReadOperation = { _, _, receive in
                await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
            }
            let controller = ExplorerWindow(layoutDefaults: defaults, gitReader: { _ in nil },
                standardLocations: { [] }, readDirectory: empty)
            controller.address.readFolders = { _, _ in [] }
            controller.window?.isReleasedWhenClosed = false
            controller.history.visit(root)
            if companion {
                controller.openCompanion(.folder(root), readDirectory: empty)
                controller.companion?.address.readFolders = { _, _ in [] }
                controller.secondaryIsActive = true
            }
            controller.presentFileUndoReport = { [weak self, id = controller.id] report in
                self?.deliveries.append((id, report))
            }
            windows.append(controller)
            application.controllers.append(controller)
            return controller
        }

        func action(_ name: String = "receipt") -> UndoAction {
            UndoAction(location: root.appendingPathComponent(name), inverse: .move(root.appendingPathComponent("original-\(name)")),
                fingerprint: nil, title: "Move")
        }

        func start(_ controller: ExplorerWindow) async throws -> Task<Void, Never> {
            controller.undoOperation(nil)
            let task = try #require(application.operationTask)
            await barrier.waitUntilEntered()
            return task
        }

        func cleanup() async {
            NSApp.delegate = application
            application.operationTask?.cancel()
            await barrier.finish(phase: .preflight, error: CancellationError())
            await application.operationTask?.value
            var tasks: [Task<Void, Never>] = []
            for controller in windows {
                tasks += [controller.listingTask, controller.gitTask, controller.companion?.task,
                          controller.companion?.gitTask, controller.browser.detailsFitTask,
                          controller.browser.automaticDetailsFitTask,
                          controller.companion?.browser.detailsFitTask,
                          controller.companion?.browser.automaticDetailsFitTask].compactMap { $0 }
                tasks += Array(controller.address.folderTasks.values)
                if let pane = controller.companion { tasks += Array(pane.address.folderTasks.values) }
                if let sheet = controller.window?.attachedSheet { controller.window?.endSheet(sheet) }
                controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
                controller.window?.delegate = nil
                controller.close()
            }
            application.activityPanel?.window?.isReleasedWhenClosed = false
            application.activityPanel?.close()
            for task in tasks { task.cancel(); await task.value }
            await Task.yield()
            windows.removeAll()
            pasteboard.releaseGlobally()
            do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
            for (key, value) in preferences { UserDefaults.standard.set(value, forKey: key) }
            defaults.removePersistentDomain(forName: suite)
            NSApp.delegate = previousDelegate
            withExtendedLifetime(application) {}
        }
    }

    private func withFixture(_ body: @MainActor (Fixture) async throws -> Void) async throws {
        let fixture = try Fixture()
        do { try await body(fixture) }
        catch { await fixture.cleanup(); throw error }
        await fixture.cleanup()
    }

    @Test(arguments: [false, true])
    func successUsesGlobalGroupFromEitherPane(companion: Bool) async throws {
        try await withFixture { fixture in
            let origin = fixture.window(companion: companion)
            let old = fixture.action("older"), current = fixture.action("current")
            let copy = current
            #expect(copy.receiptID == current.receiptID)
            #expect(fixture.action("current").receiptID != current.receiptID)
            fixture.application.undoStack = [[old], [current]]
            let task = try await fixture.start(origin)
            #expect(!origin.validateMenuItem(NSMenuItem(title: "Undo", action: #selector(ExplorerWindow.undoOperation(_:)), keyEquivalent: "")))
            await fixture.barrier.finish(completed: [0])
            await task.value
            #expect(fixture.application.undoStack.map { $0.map(\.receiptID) } == [[old.receiptID]])
            #expect(fixture.application.fileUndoReports.isEmpty)
            #expect(fixture.deliveries.isEmpty)
            #expect(!fixture.application.isOperating)
        }
    }

    @Test
    func preflightRetainsAutomaticGroupAndOriginalError() async throws {
        try await withFixture { fixture in
            let origin = fixture.window()
            let action = fixture.action()
            let error = NSError(domain: "UndoFixture", code: 71, userInfo: [NSLocalizedDescriptionKey: "Receipt changed"])
            fixture.application.undoStack = [[action]]
            let task = try await fixture.start(origin)
            await fixture.barrier.finish(unstarted: [0], phase: .preflight, error: error)
            await task.value
            #expect(fixture.application.undoStack.last?.first?.receiptID == action.receiptID)
            let delivered = try #require(fixture.deliveries.first?.1)
            #expect(delivered.title == "Undo did not start")
            #expect((delivered.report.originalError as? NSError) === error)
            #expect(delivered.message.contains("Receipt changed"))
            #expect(delivered.status(at: 0) == "Not attempted")
        }
    }

    @Test
    func cancelledPreflightKeepsAutomaticGroup() async throws {
        try await withFixture { fixture in
            let origin = fixture.window()
            let action = fixture.action()
            fixture.application.undoStack = [[action]]
            let task = try await fixture.start(origin)
            task.cancel()
            await fixture.barrier.finish(unstarted: [0], phase: .preflight, error: CancellationError())
            await task.value
            #expect(fixture.application.undoStack.last?.first?.receiptID == action.receiptID)
            let retained = try #require(fixture.application.fileUndoReports.first)
            #expect(retained.report.originalError is CancellationError)
            #expect(retained.report.failedOrUncertainOriginalIndex == nil)
            #expect(retained.report.unstartedOriginalIndices == [0])
            #expect(fixture.deliveries.first?.1.title == "Undo did not start")
        }
    }

    @Test(arguments: [false, true])
    func lateFailureQuarantinesWholeGroupPreservingSafeOlderUndo(hasOlder: Bool) async throws {
        try await withFixture { fixture in
            let origin = fixture.window()
            let old = fixture.action("older")
            let actions = [fixture.action("unstarted"), fixture.action("uncertain"), fixture.action("completed")]
            fixture.application.undoStack = (hasOlder ? [[old]] : []) + [actions]
            let task = try await fixture.start(origin)
            await fixture.barrier.finish(completed: [2], uncertain: 1, unstarted: [0], phase: .execution,
                error: ExplorerError.changedSinceOperation)
            await task.value
            #expect(fixture.application.undoStack.map { $0.map(\.receiptID) } == (hasOlder ? [[old.receiptID]] : []))
            let retained = try #require(fixture.application.fileUndoReports.first)
            #expect(retained.report.originalActions.map(\.receiptID) == actions.map(\.receiptID))
            #expect(actions.indices.map { retained.status(at: $0) } == ["Not attempted", "Possibly changed", "Completed"])
            let menu = NSMenuItem(title: "Undo", action: #selector(ExplorerWindow.undoOperation(_:)), keyEquivalent: "")
            #expect(origin.validateMenuItem(menu) == hasOlder)
            #expect(origin.browser.activity.title.contains("needs attention"))
        }
    }

    @Test(arguments: [false, true])
    func zeroCompletedAndCancellationStillDisclosePossibleChanges(cancelled: Bool) async throws {
        try await withFixture { fixture in
            let origin = fixture.window()
            fixture.application.undoStack = [[fixture.action()]]
            let task = try await fixture.start(origin)
            if cancelled { task.cancel() }
            let error: any Error = cancelled ? CancellationError() : ExplorerError.changedSinceOperation
            await fixture.barrier.finish(uncertain: 0, phase: .execution, error: error)
            await task.value
            let retained = try #require(fixture.application.fileUndoReports.first)
            #expect(retained.report.completedOriginalIndices.isEmpty)
            #expect(retained.report.failedOrUncertainOriginalIndex == 0)
            #expect((retained.report.originalError is CancellationError) == cancelled)
            #expect(retained.message.contains("0 actions completed"))
            #expect(retained.message.contains("may have changed files"))
            #expect(retained.message.contains("Automatic Undo of this group is unavailable"))
            #expect(fixture.application.undoStack.isEmpty)
            #expect(fixture.deliveries.count == 1)
        }
    }

    @Test(arguments: [false, true])
    func insertionOrSamePathReplacementCannotConsumeUnrelatedGroup(replace: Bool) async throws {
        try await withFixture { fixture in
            let origin = fixture.window()
            let old = fixture.action("older"), captured = fixture.action("same-path")
            fixture.application.undoStack = [[old], [captured]]
            let task = try await fixture.start(origin)
            let unrelated = fixture.action("same-path")
            if replace { fixture.application.undoStack[1] = [unrelated] }
            else { fixture.application.undoStack.append([unrelated]) }
            await fixture.barrier.finish(uncertain: 0, phase: .execution, error: ExplorerError.changedSinceOperation)
            await task.value
            #expect(fixture.application.undoStack.map { $0.map(\.receiptID) } == [[old.receiptID], [unrelated.receiptID]])
            #expect(fixture.application.fileUndoReports.first?.report.originalActions.first?.receiptID == captured.receiptID)
        }
    }

    @Test(arguments: [false, true])
    func successCannotConsumeReplacementOrReorderedSequence(reorder: Bool) async throws {
        try await withFixture { fixture in
            let origin = fixture.window()
            let captured = [fixture.action("first"), fixture.action("second")]
            fixture.application.undoStack = [captured]
            let task = try await fixture.start(origin)
            let replacement = reorder ? Array(captured.reversed()) : [fixture.action("first"), fixture.action("second")]
            fixture.application.undoStack[0] = replacement
            await fixture.barrier.finish(completed: [1, 0])
            await task.value
            #expect(fixture.application.undoStack.map { $0.map(\.receiptID) } == [replacement.map(\.receiptID)])
        }
    }

    @Test
    func successRemovesCapturedGroupBelowNewerGroup() async throws {
        try await withFixture { fixture in
            let origin = fixture.window()
            let captured = fixture.action(), newer = fixture.action("newer")
            fixture.application.undoStack = [[captured]]
            let task = try await fixture.start(origin)
            fixture.application.undoStack.append([newer])
            await fixture.barrier.finish(completed: [0])
            await task.value
            #expect(fixture.application.undoStack.last?.first?.receiptID == newer.receiptID)
            #expect(fixture.application.undoStack.count == 1)
        }
    }

    @Test(arguments: [false, true])
    func originDeliveryOrClosedOriginActivityFallback(closed: Bool) async throws {
        try await withFixture { fixture in
            let origin = fixture.window()
            let other = fixture.window()
            let actions = [fixture.action("unstarted"), fixture.action("uncertain"), fixture.action("completed")]
            fixture.application.undoStack = [actions]
            let task = try await fixture.start(origin)
            // Changes application routing deterministically, without claiming OS focus behavior.
            fixture.application.controllers = [other]
            #expect(fixture.application.active === other)
            if closed { origin.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
            await fixture.barrier.finish(completed: [2], uncertain: 1, unstarted: [0], phase: .execution,
                error: ExplorerError.changedSinceOperation)
            await task.value
            #expect(fixture.application.fileUndoReports.count == 1)
            if closed {
                #expect(fixture.deliveries.isEmpty)
                let panel = try #require(fixture.application.activityPanel)
                #expect(panel.undoReports.first?.report.originalActions.map(\.receiptID) == actions.map(\.receiptID))
                #expect(panel.window?.subtitle.contains("need attention") == true)
            } else {
                #expect(fixture.deliveries.map(\.0) == [origin.id])
            }
            #expect(!other.browser.status.stringValue.contains("Undo stopped"))
        }
    }

    @Test
    func defaultSheetBoundsLargeGroupAndShowsRetainedActivity() async throws {
        try await withFixture { fixture in
            let origin = fixture.window()
            origin.presentFileUndoReport = nil
            let window = try #require(origin.window)
            window.animationBehavior = .none
            window.makeKeyAndOrderFront(nil)
            let completion = FileUndoSheetCompletion()
            defer { completion.finish() }
            let nativeSheet = origin.fileCommandSheet
            var presented: NSAlert?
            origin.fileCommandSheet = { alert, owner, finished in
                presented = alert
                nativeSheet(alert, owner) { response in
                    finished(response)
                    completion.signal()
                }
            }
            let count = 1_024
            let actions = (0..<count).map {
                fixture.action("recorded-\($0)-" + String(repeating: "long-path-", count: 20))
            }
            fixture.application.undoStack = [actions]
            let task = try await fixture.start(origin)
            await fixture.barrier.finish(completed: Array((1..<count).reversed()), uncertain: 0,
                phase: .execution, error: NSError(domain: "UndoFixture", code: 72,
                    userInfo: [NSLocalizedDescriptionKey: "Original large-group failure"]))
            await task.value
            let alert = try #require(presented)
            #expect(window.attachedSheet === alert.window)
            #expect(alert.informativeText.count < 2_048)
            #expect(alert.informativeText.contains("1023 actions completed"))
            #expect(alert.informativeText.contains("1 possibly changed"))
            #expect(alert.informativeText.contains("Original large-group failure"))
            #expect(!alert.informativeText.contains(actions[0].recordedLocation.path))
            let showActivity = try #require(alert.buttons.first { $0.title == "Show Activity" })
            showActivity.performClick(nil)
            try await completion.wait()
            let panel = try #require(fixture.application.activityPanel)
            let retained = try #require(panel.undoReports.first)
            #expect(retained.report.originalActions.map(\.receiptID) == actions.map(\.receiptID))
            #expect(retained.details(at: count - 1).contains(actions[count - 1].recordedLocation.path))
            #expect(fixture.application.undoStack.isEmpty)
        }
    }

    @Test
    func activityDisplaysRecordedPathsAndClassificationsWithoutFiles() async throws {
        try await withFixture { fixture in
            let actions = [fixture.action("never-attempted"), fixture.action("possibly-changed"), fixture.action("completed")]
            let report = FileUndoReport(originalActions: actions, completedOriginalIndices: [2],
                failedOrUncertainOriginalIndex: 1, unstartedOriginalIndices: [0], rejectionPhase: .execution,
                originalError: NSError(domain: "UndoFixture", code: 19, userInfo: [NSLocalizedDescriptionKey: "Original failure"]))
            let retained = try #require(fixture.application.reconcileFileUndo(report, captured: actions))
            fixture.application.showActivity(nil)
            let panel = try #require(fixture.application.activityPanel)
            #expect(panel.undoReports.map(\.id) == [retained.id])
            #expect(retained.summary.contains("1 completed · 1 possibly changed · 1 not attempted"))
            #expect(retained.message.contains("Original failure"))
            for index in actions.indices {
                #expect(retained.details(at: index).contains(actions[index].recordedLocation.path))
                let destination = try #require(actions[index].recordedMoveDestination)
                #expect(retained.details(at: index).contains(destination.path))
            }
            let filterItem = panel.toolbar(panel.window!.toolbar!, itemForItemIdentifier: NSToolbarItem.Identifier("ActivityFilter"), willBeInsertedIntoToolbar: false)
            let filter = try #require(filterItem?.view as? NSSegmentedControl)
            filter.selectedSegment = 1
            _ = filter.sendAction(filter.action, to: filter.target)
            let tables = descendants(panel.window!.contentView!).compactMap { $0 as? NSTableView }
            let history = try #require(tables.first { $0.tableColumns.first?.identifier.rawValue == "operation" })
            let items = try #require(tables.first { $0 !== history })
            #expect(panel.numberOfRows(in: history) == 1)
            #expect(panel.numberOfRows(in: items) == 3)
            let status = try #require(items.tableColumns.first { $0.identifier.rawValue == "status" })
            for index in actions.indices {
                let cell = panel.tableView(items, viewFor: status, row: index) as? NSTableCellView
                #expect(cell?.textField?.stringValue == retained.status(at: index))
            }
        }
    }

    private func descendants(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { descendants($0) }
    }
}
}
