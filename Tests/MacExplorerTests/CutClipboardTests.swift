import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private final class CutClipboardMemoryContents: CutClipboardContents {
    var changeCount = 0
    private var urls: [URL] = []
    var rejectsWrite = false
    var beforeReplacement: (() -> Void)?
    var afterRead: (() -> Void)?
    private(set) var replacements = 0

    var fileURLs: [URL] {
        let captured = urls
        let callback = afterRead
        afterRead = nil
        callback?()
        return captured
    }

    func replaceFileURLs(_ urls: [URL], ifUnchanged count: Int) -> Int? {
        beforeReplacement?()
        guard count == changeCount, !rejectsWrite else { return nil }
        replacements += 1
        self.urls = urls
        changeCount += 1
        return changeCount
    }

    func externalReplacement(_ urls: [URL]) {
        self.urls = urls
        changeCount += 1
    }
}

@MainActor
private final class CutClipboardWindowFixture {
    let root: URL
    let source: URL
    let destination: URL
    let files: [URL]
    let pasteboard: NSPasteboard
    let application: ExplorerApp
    let defaults: UserDefaults
    private var windows: [ExplorerWindow] = []
    private let previousDelegate: (any NSApplicationDelegate)?
    private let preferences: [(String, Any?)]
    private let suite: String

    init(contents: (any CutClipboardContents)? = nil) throws {
        suite = "CutClipboard-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        root = try AppKitWindowTests.temporaryRoot(suite)
        source = root.appendingPathComponent("source", isDirectory: true)
        destination = root.appendingPathComponent("destination", isDirectory: true)
        files = [source.appendingPathComponent("first.txt"), source.appendingPathComponent("second.txt")]
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        for file in files { try Data(file.lastPathComponent.utf8).write(to: file) }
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
        for (key, value) in isolated { UserDefaults.standard.set(value, forKey: key); defaults.set(value, forKey: key) }
        pasteboard = NSPasteboard.withUniqueName()
        application = ExplorerApp(operations: FileOperations(journal: root.appendingPathComponent("operations.json")),
                                  pasteboard: pasteboard, cutClipboard: contents.map { CutClipboard(contents: $0) })
        NSApp.delegate = application
    }

    func window() -> ExplorerWindow {
        let controller = ExplorerWindow(layoutDefaults: defaults, standardLocations: { [] }, readDirectory: { _, _, receive in
            await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
        })
        controller.address.readFolders = { _, _ in [] }
        controller.gitReader = { _ in nil }
        controller.window?.isReleasedWhenClosed = false
        windows.append(controller)
        // Leave controllers unregistered so an expected operation error cannot present a sheet.
        return controller
    }

    func selectFiles(in controller: ExplorerWindow) throws {
        controller.history.visit(source)
        controller.browser.display(try files.map { try FileEntry(url: $0) }, directory: source)
        controller.browser.select(urls: files)
    }

    func cleanup() async {
        NSApp.delegate = application
        if let task = application.operationTask { task.cancel(); await task.value }
        var tasks: [Task<Void, Never>] = []
        for controller in windows {
            if let sheet = controller.window?.attachedSheet {
                controller.window?.endSheet(sheet)
                sheet.orderOut(nil)
            }
            tasks += [controller.listingTask, controller.gitTask, controller.companion?.gitTask, controller.companion?.task,
                      controller.browser.detailsFitTask, controller.browser.automaticDetailsFitTask].compactMap { $0 }
            tasks += Array(controller.address.folderTasks.values)
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            controller.window?.delegate = nil
            controller.close()
        }
        for task in tasks { task.cancel(); await task.value }
        await Task.yield()
        windows = []
        pasteboard.releaseGlobally()
        do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        for (key, value) in preferences { UserDefaults.standard.set(value, forKey: key) }
        defaults.removePersistentDomain(forName: suite)
        NSApp.delegate = previousDelegate
        withExtendedLifetime(application) {}
    }
}

@MainActor
private func withCutClipboardWindow(contents: (any CutClipboardContents)? = nil,
                                    _ body: @MainActor (CutClipboardWindowFixture) async throws -> Void) async throws {
    let fixture = try CutClipboardWindowFixture(contents: contents)
    do { try await body(fixture) }
    catch { await fixture.cleanup(); throw error }
    await fixture.cleanup()
}

extension AppKitWindowTests {
@Suite @MainActor
struct CutClipboardWindowTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["MAC_EXPLORER_APPKIT_TEST_HOST"] == "1",
                   "Run scripts/test-appkit.sh for real clipboard error sheet checks"))
    func committedMoveSurvivesClipboardRewriteRejection() async throws {
        let contents = CutClipboardMemoryContents()
        try await withCutClipboardWindow(contents: contents) { fixture in
            let controller = fixture.window()
            fixture.application.controllers = [controller]
            controller.window?.orderFront(nil)
            try fixture.selectFiles(in: controller)
            controller.cut(nil)
            contents.rejectsWrite = true
            controller.history.visit(fixture.destination)
            controller.paste(nil)
            let task = try #require(fixture.application.operationTask)
            await task.value

            let record = try #require(fixture.application.records.first)
            #expect(record.title == "Move")
            #expect(record.finished != nil)
            #expect(record.completed == 2 && record.failed == 0)
            #expect(ActivityOutcome(record: record, isActive: false) == .completed)
            #expect(record.items.allSatisfy { $0.outcome == .completed && $0.message == nil })
            let progress = try #require(record.transferProgress)
            #expect(progress.phase == "verifying")
            #expect(progress.totalBytes == nil && progress.fractionCompleted == nil)
            #expect(!fixture.application.isOperating)
            #expect(controller.browser.activity.title == "Activity")
            #expect(fixture.application.cutClipboard.ownedSourceURLs.isEmpty)
            #expect(fixture.application.cutClipboard.capturePaste()?.mode == .copy)

            let sheet = try #require(controller.window?.attachedSheet)
            @MainActor func text(in view: NSView) -> [String] {
                if let field = view as? NSTextField { return [field.stringValue] }
                return view.subviews.flatMap { text(in: $0) }
            }
            let messages = text(in: try #require(sheet.contentView))
            #expect(messages.contains(CutClipboard.WriteError.rejected.localizedDescription))
            let saved = try await fixture.application.operations.previousRecords()
            #expect(saved.first?.id == record.id)
            #expect(saved.first?.completed == 2 && saved.first?.failed == 0)
            #expect(saved.first?.transferProgress?.phase == progress.phase)
            #expect(saved.first?.transferProgress?.completedBytes == progress.completedBytes)
            #expect(saved.first?.transferProgress?.currentPath == progress.currentPath)
            let undo = try #require(fixture.application.undoStack.last)
            #expect(undo.count == 2)
            for file in fixture.files {
                #expect(!FileManager.default.fileExists(atPath: file.path))
                #expect(try Data(contentsOf: fixture.destination.appendingPathComponent(file.lastPathComponent)) == Data(file.lastPathComponent.utf8))
            }
            controller.window?.endSheet(sheet)
            sheet.orderOut(nil)
            try await fixture.application.operations.undo(undo)
            #expect(fixture.files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        }
    }

    @Test func emptyAndForbiddenRouteCutCannotAdoptExistingClipboard() async throws {
        try await withCutClipboardWindow { fixture in
            let controller = fixture.window()
            try fixture.application.cutClipboard.write(fixture.files, cut: false)
            controller.cut(nil)
            #expect(fixture.application.cutClipboard.ownedSourceURLs.isEmpty)
            try fixture.selectFiles(in: controller)
            let scope = try ScopedTagLocation(tag: "Cut fixture", roots: [fixture.source])
            controller.history.visit(.scopedTag(scope))
            let count = fixture.pasteboard.changeCount
            controller.cut(nil)
            controller.copy(nil)
            controller.paste(nil)
            controller.movePastedItems(nil)
            #expect(fixture.pasteboard.changeCount == count)
            #expect(fixture.application.cutClipboard.ownedSourceURLs.isEmpty)
            #expect(fixture.application.operationTask == nil)
        }
    }

    @Test func selectedCutMovesOnceClearsPayloadAndPreservesUndo() async throws {
        try await withCutClipboardWindow { fixture in
            let controller = fixture.window()
            try fixture.selectFiles(in: controller)
            controller.cut(nil)
            #expect(fixture.application.cutClipboard.ownedSourceURLs == fixture.files)
            controller.history.visit(fixture.destination)
            controller.paste(nil)
            let task = try #require(fixture.application.operationTask)
            await task.value
            #expect(fixture.application.records.first?.completed == 2)
            #expect(fixture.application.undoStack.last?.count == 2)
            #expect(fixture.application.cutClipboard.capturePaste() == nil)
            for file in fixture.files {
                #expect(!FileManager.default.fileExists(atPath: file.path))
                #expect(FileManager.default.fileExists(atPath: fixture.destination.appendingPathComponent(file.lastPathComponent).path))
            }
            controller.paste(nil)
            #expect(fixture.application.operationTask == nil)
            let undo = try #require(fixture.application.undoStack.last)
            try await fixture.application.operations.undo(undo)
            #expect(fixture.files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        }
    }

    @Test func clipboardReplacementBeforeDispatchPreventsMove() async throws {
        for cut in [false, true] {
            try await withCutClipboardWindow { fixture in
                let controller = fixture.window()
                try fixture.selectFiles(in: controller)
                controller.cut(nil)
                let paste = try #require(fixture.application.cutClipboard.capturePaste())
                controller.transfer(paste.urls, to: fixture.destination, mode: paste.mode, clipboardPaste: paste)
                let task = try #require(fixture.application.operationTask)
                controller.browser.select(urls: [fixture.files[1]])
                if cut { controller.cut(nil) } else { controller.copy(nil) }
                await task.value
                #expect(fixture.application.records.isEmpty)
                #expect(fixture.files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
                #expect(fixture.application.cutClipboard.capturePaste()?.urls == [fixture.files[1]])
                #expect(fixture.application.cutClipboard.capturePaste()?.mode == (cut ? .move : .copy))
            }
        }
    }

    @Test func unrelatedMovePreservesOwnedCut() async throws {
        try await withCutClipboardWindow { fixture in
            let controller = fixture.window()
            try fixture.application.cutClipboard.write([fixture.files[0]], cut: true)
            let paste = try #require(fixture.application.cutClipboard.capturePaste())
            controller.transfer([fixture.files[1]], to: fixture.destination, mode: .move)
            let task = try #require(fixture.application.operationTask)
            await task.value
            #expect(fixture.application.records.first?.completed == 1)
            #expect(fixture.application.cutClipboard.isCurrent(paste))
            #expect(fixture.application.cutClipboard.ownedSourceURLs == [fixture.files[0]])
        }
    }

    @Test func transferThrowWithoutResultRetainsOwnedCut() async throws {
        try await withCutClipboardWindow { fixture in
            let controller = fixture.window()
            try fixture.application.cutClipboard.write(fixture.files, cut: true)
            let paste = try #require(fixture.application.cutClipboard.capturePaste())
            controller.transfer(paste.urls, to: fixture.root.appendingPathComponent("absent"), mode: paste.mode, clipboardPaste: paste)
            let task = try #require(fixture.application.operationTask)
            await task.value
            #expect(fixture.application.records.isEmpty)
            #expect(fixture.application.cutClipboard.isCurrent(paste))
            #expect(fixture.application.cutClipboard.capturePaste()?.urls == fixture.files)
            #expect(fixture.files.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
        }
    }

    @Test func activationReconcilesExternalReplacementOnPrivatePasteboard() async throws {
        try await withCutClipboardWindow { fixture in
            try fixture.application.cutClipboard.write(fixture.files, cut: true)
            let old = try #require(fixture.application.cutClipboard.capturePaste())
            fixture.pasteboard.clearContents()
            #expect(fixture.pasteboard.writeObjects([fixture.files[1] as NSURL]))
            fixture.application.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
            #expect(fixture.application.cutClipboard.ownedSourceURLs.isEmpty)
            #expect(!fixture.application.cutClipboard.isCurrent(old))
            #expect(fixture.application.cutClipboard.capturePaste()?.mode == .copy)
        }
    }

    @Test func windowCopyReplacesCutAndExplicitMoveKeepsCopyPayloadUnowned() async throws {
        try await withCutClipboardWindow { fixture in
            let controller = fixture.window()
            try fixture.selectFiles(in: controller)
            controller.cut(nil)
            controller.copy(nil)
            #expect(fixture.application.cutClipboard.ownedSourceURLs.isEmpty)
            #expect(fixture.application.cutClipboard.capturePaste()?.mode == .copy)
            let count = fixture.pasteboard.changeCount
            controller.history.visit(fixture.destination)
            controller.movePastedItems(nil)
            let task = try #require(fixture.application.operationTask)
            await task.value
            #expect(fixture.application.records.first?.title == "Move")
            #expect(fixture.application.records.first?.completed == 2)
            #expect(fixture.pasteboard.changeCount == count)
            #expect(fixture.application.cutClipboard.capturePaste()?.urls == fixture.files)
            #expect(fixture.application.cutClipboard.ownedSourceURLs.isEmpty)
        }
    }

    @Test func actualPartialMoveDoesNotRetryAlreadyMovedSource() async throws {
        try await withCutClipboardWindow { fixture in
            let clipboard = fixture.application.cutClipboard
            try Data("existing".utf8).write(to: fixture.destination.appendingPathComponent(fixture.files[1].lastPathComponent))
            try clipboard.write(fixture.files, cut: true)
            let paste = try #require(clipboard.capturePaste())
            let partial = try await fixture.application.operations.transfer(paste.urls, to: fixture.destination, mode: paste.mode,
                collision: { _, _ in .skip }, progress: { _ in })
            #expect(partial.record.items.map(\.outcome) == [.completed, .skipped])
            try clipboard.complete(paste, items: partial.record.items)
            let retry = try #require(clipboard.capturePaste())
            #expect(retry.urls == [fixture.files[1]])
            let completed = try await fixture.application.operations.transfer(retry.urls, to: fixture.destination, mode: retry.mode,
                collision: { _, _ in .keepBoth }, progress: { _ in })
            #expect(completed.record.items.map(\.source) == [fixture.files[1]])
            #expect(completed.record.completed == 1)
            try clipboard.complete(retry, items: completed.record.items)
            #expect(clipboard.capturePaste() == nil)
        }
    }

    @Test func actualFailedCancelledAndSkippedMovesPreserveOriginalMetadata() async throws {
        for (choice, outcome) in [(CollisionChoice.replace, ItemOutcome.failed), (.cancel, .cancelled), (.skip, .skipped)] {
            try await withCutClipboardWindow { fixture in
                let file = fixture.files[0]
                let date = Date(timeIntervalSince1970: 1_700_000_000)
                try FileTags.write([FileTag("Cut metadata fixture", color: 2)], to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o640, .modificationDate: date], ofItemAtPath: file.path)
                let originalData = try Data(contentsOf: file)
                let originalTags = try FileTags.read(file)
                let clipboard = fixture.application.cutClipboard
                try clipboard.write([file], cut: true)
                let paste = try #require(clipboard.capturePaste())
                let result = try await fixture.application.operations.transfer([file], to: fixture.source, mode: .move,
                    collision: { _, _ in choice }, progress: { _ in })
                #expect(result.record.items.first?.outcome == outcome)
                try clipboard.complete(paste, items: result.record.items)
                #expect(clipboard.isCurrent(paste))
                #expect(clipboard.capturePaste()?.urls == [file])
                #expect(try Data(contentsOf: file) == originalData)
                #expect(try FileTags.read(file) == originalTags)
                let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
                #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o640)
                #expect(attributes[.modificationDate] as? Date == date)
                #expect(result.undo.isEmpty)
            }
        }
    }
}
}

private actor CutCompletionGate {
    private var arrived = false
    private var arrival: CheckedContinuation<Void, Never>?
    private var departure: CheckedContinuation<Void, Never>?

    func pause() async {
        arrived = true
        arrival?.resume(); arrival = nil
        await withCheckedContinuation { departure = $0 }
    }

    func waitForArrival() async {
        if !arrived { await withCheckedContinuation { arrival = $0 } }
    }

    func release() { departure?.resume(); departure = nil }
}

@Suite(.serialized) @MainActor
struct CutClipboardTests {
    private let first = URL(fileURLWithPath: "/cut-clipboard-fixture/first")
    private let second = URL(fileURLWithPath: "/cut-clipboard-fixture/second")

    private func item(_ url: URL, _ outcome: ItemOutcome) -> OperationItem {
        OperationItem(source: url, outcome: outcome)
    }

    @Test func emptyCutDoesNotAdoptExistingCopiedURLs() throws {
        let contents = CutClipboardMemoryContents()
        contents.externalReplacement([first])
        let clipboard = CutClipboard(contents: contents)
        try clipboard.write([], cut: true)
        #expect(clipboard.ownedSourceURLs.isEmpty)
        #expect(clipboard.capturePaste()?.mode == .copy)
        #expect(contents.fileURLs == [first])
        #expect(contents.replacements == 0)
    }

    @Test func successfulCutOwnsOnlyItsWrittenURLsAndCopyReleasesIntent() throws {
        let contents = CutClipboardMemoryContents()
        let clipboard = CutClipboard(contents: contents)
        try clipboard.write([first], cut: true)
        #expect(clipboard.ownedSourceURLs == [first])
        #expect(clipboard.capturePaste()?.mode == .move)
        try clipboard.write([second], cut: false)
        #expect(clipboard.ownedSourceURLs.isEmpty)
        #expect(clipboard.capturePaste()?.urls == [second])
        #expect(clipboard.capturePaste()?.mode == .copy)
    }

    @Test func externalSameURLReplacementInvalidatesCutByCount() throws {
        let contents = CutClipboardMemoryContents()
        let clipboard = CutClipboard(contents: contents)
        try clipboard.write([first], cut: true)
        let paste = try #require(clipboard.capturePaste())
        contents.externalReplacement([first])
        #expect(!clipboard.isCurrent(paste))
        #expect(clipboard.ownedSourceURLs.isEmpty)
        #expect(clipboard.capturePaste()?.mode == .copy)
    }

    @Test func rejectedCutOrCopyWriteNeverClaimsOldPayload() throws {
        for cut in [true, false] {
            let contents = CutClipboardMemoryContents()
            let clipboard = CutClipboard(contents: contents)
            try clipboard.write([first], cut: true)
            contents.rejectsWrite = true
            #expect(throws: CutClipboard.WriteError.self) { try clipboard.write([second], cut: cut) }
            #expect(clipboard.ownedSourceURLs.isEmpty)
            #expect(clipboard.capturePaste()?.mode == .copy)
            #expect(contents.fileURLs == [first])
        }
    }

    @Test func completionClearsOwnedPayloadAndCannotBeReplayed() throws {
        let contents = CutClipboardMemoryContents()
        let clipboard = CutClipboard(contents: contents)
        try clipboard.write([first], cut: true)
        let paste = try #require(clipboard.capturePaste())
        try clipboard.complete(paste, items: [item(first, .completed)])
        #expect(clipboard.ownedSourceURLs.isEmpty)
        #expect(contents.fileURLs.isEmpty)
        #expect(clipboard.capturePaste() == nil)
        #expect(!clipboard.isCurrent(paste))
        let writes = contents.replacements
        try clipboard.complete(paste, items: [item(first, .completed)])
        #expect(contents.replacements == writes)
    }

    @Test func partialResultRetriesOnlyFailedCancelledSkippedAndPendingSources() throws {
        let contents = CutClipboardMemoryContents()
        let clipboard = CutClipboard(contents: contents)
        let urls = (0..<6).map { URL(fileURLWithPath: "/cut-clipboard-fixture/source-\($0)") }
        try clipboard.write(urls, cut: true)
        let paste = try #require(clipboard.capturePaste())
        try clipboard.complete(paste, items: [item(urls[0], .completed), item(urls[1], .failed),
            item(urls[2], .cancelled), item(urls[3], .skipped), item(urls[4], .running), item(second, .completed)])
        let retry = try #require(clipboard.capturePaste())
        #expect(retry.urls == Array(urls.dropFirst()))
        #expect(contents.fileURLs == retry.urls)
        #expect(clipboard.ownedSourceURLs == retry.urls)
        #expect(retry.session?.id != paste.session?.id)
        #expect(retry.changeCount != paste.changeCount)
        #expect(!retry.urls.contains(urls[0]))
        #expect(!clipboard.isCurrent(paste))
        try clipboard.complete(paste, items: urls.map { item($0, .completed) })
        #expect(clipboard.capturePaste()?.urls == retry.urls)
        try clipboard.complete(retry, items: retry.urls.map { item($0, .completed) })
        #expect(clipboard.capturePaste() == nil)
    }

    @Test func noCompletedOutcomesLeavePayloadAndSessionUnchanged() throws {
        for outcome in [ItemOutcome.failed, .cancelled, .skipped, .running] {
            let contents = CutClipboardMemoryContents()
            let clipboard = CutClipboard(contents: contents)
            try clipboard.write([first, second], cut: true)
            let paste = try #require(clipboard.capturePaste())
            try clipboard.complete(paste, items: [item(first, outcome)])
            #expect(clipboard.isCurrent(paste))
            #expect(clipboard.capturePaste()?.urls == [first, second])
            #expect(contents.replacements == 1)
        }
    }

    @Test func replacementDuringPayloadReadAbortsCapture() throws {
        let contents = CutClipboardMemoryContents()
        let clipboard = CutClipboard(contents: contents)
        try clipboard.write([first], cut: true)
        contents.afterRead = { contents.externalReplacement([second]) }
        #expect(clipboard.capturePaste() == nil)
        #expect(clipboard.ownedSourceURLs.isEmpty)
        #expect(clipboard.capturePaste()?.urls == [second])
        #expect(clipboard.capturePaste()?.mode == .copy)
    }

    @Test func lateCompletionPreservesNewCutCopyAndExternalReplacement() async throws {
        for replacement in 0..<3 {
            let contents = CutClipboardMemoryContents()
            let clipboard = CutClipboard(contents: contents)
            try clipboard.write([first], cut: true)
            let paste = try #require(clipboard.capturePaste())
            let gate = CutCompletionGate()
            let completed = item(first, .completed)
            let operation = Task { @MainActor in
                await gate.pause()
                try clipboard.complete(paste, items: [completed])
            }
            await gate.waitForArrival()
            switch replacement {
            case 0: try clipboard.write([second], cut: true)
            case 1: try clipboard.write([second], cut: false)
            default: contents.externalReplacement([second])
            }
            let currentCount = contents.changeCount
            await gate.release()
            try await operation.value
            #expect(contents.fileURLs == [second])
            #expect(contents.changeCount == currentCount)
            #expect(clipboard.ownedSourceURLs == (replacement == 0 ? [second] : []))
        }
    }

    @Test func tokenProtectsNewCutEvenIfAdapterReusesChangeCount() throws {
        let contents = CutClipboardMemoryContents()
        let clipboard = CutClipboard(contents: contents)
        try clipboard.write([first], cut: true)
        let old = try #require(clipboard.capturePaste())
        try clipboard.write([second], cut: true)
        contents.changeCount = old.changeCount - 1
        try clipboard.write([first], cut: true)
        #expect(clipboard.capturePaste()?.changeCount == old.changeCount)
        #expect(!clipboard.isCurrent(old))
        try clipboard.complete(old, items: [item(first, .completed)])
        #expect(clipboard.ownedSourceURLs == [first])
    }

    @Test func rewriteFailureReleasesOwnershipAndReportsFailure() throws {
        let contents = CutClipboardMemoryContents()
        let clipboard = CutClipboard(contents: contents)
        try clipboard.write([first, second], cut: true)
        let paste = try #require(clipboard.capturePaste())
        contents.rejectsWrite = true
        #expect(throws: CutClipboard.WriteError.self) {
            try clipboard.complete(paste, items: [item(first, .completed)])
        }
        #expect(clipboard.ownedSourceURLs.isEmpty)
        #expect(!clipboard.isCurrent(paste))
    }

    @Test func externalReplacementAtRewriteGuardSurvives() throws {
        let contents = CutClipboardMemoryContents()
        let clipboard = CutClipboard(contents: contents)
        try clipboard.write([first], cut: true)
        let paste = try #require(clipboard.capturePaste())
        contents.beforeReplacement = { contents.externalReplacement([second]) }
        #expect(throws: CutClipboard.WriteError.self) {
            try clipboard.complete(paste, items: [item(first, .completed)])
        }
        #expect(contents.fileURLs == [second])
        #expect(contents.replacements == 1)
        #expect(clipboard.ownedSourceURLs.isEmpty)
        contents.beforeReplacement = nil
    }

    @Test func explicitMoveOfExternalURLsDoesNotClaimCutOwnership() throws {
        let contents = CutClipboardMemoryContents()
        contents.externalReplacement([first])
        let clipboard = CutClipboard(contents: contents)
        let paste = try #require(clipboard.capturePaste(forceMove: true))
        #expect(paste.mode == .move)
        #expect(paste.session == nil)
        try clipboard.complete(paste, items: [item(first, .completed)])
        #expect(contents.fileURLs == [first])
        #expect(contents.replacements == 0)
        #expect(clipboard.ownedSourceURLs.isEmpty)
    }

    @Test func explicitMoveOfOwnedURLsUsesOutcomeCleanup() throws {
        let contents = CutClipboardMemoryContents()
        let clipboard = CutClipboard(contents: contents)
        try clipboard.write([first, second], cut: true)
        let paste = try #require(clipboard.capturePaste(forceMove: true))
        #expect(paste.session != nil)
        try clipboard.complete(paste, items: [item(first, .completed), item(second, .skipped)])
        #expect(clipboard.capturePaste()?.urls == [second])
    }

    @Test func privatePasteboardRoundTripRewritesRemainingURLsAndClearsAll() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let clipboard = CutClipboard(pasteboard: pasteboard)
        try clipboard.write([first, second], cut: true)
        let paste = try #require(clipboard.capturePaste())
        #expect(paste.urls == [first, second])
        try clipboard.complete(paste, items: [item(first, .completed), item(second, .failed)])
        let retry = try #require(clipboard.capturePaste())
        #expect(retry.urls == [second])
        #expect(retry.mode == .move)
        try clipboard.complete(retry, items: [item(second, .completed)])
        #expect(clipboard.capturePaste() == nil)
        #expect(pasteboard.readObjects(forClasses: [NSURL.self])?.isEmpty != false)
    }
}
