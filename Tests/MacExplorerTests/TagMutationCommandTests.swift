import AppKit
import Darwin
import Synchronization
import Testing
@testable import ExplorerCore
@testable import MacExplorer

private final class CommandTagMemory: Sendable {
    struct State: Sendable {
        var raw: [URL: FileTags.RawAttribute] = [:]
        var descriptors: [Int32: URL] = [:]
        var nextFD: Int32 = 10
        var writes: [URL] = []
        var failedWrites: Set<URL> = []
        var unverifiedWrites: Set<URL> = []
        var unverifiedAfter: [URL: Int] = [:]
        var cancelAfterWrite = false
        var cancelled = false
        var journalCalls = 0
    }
    let state = Mutex(State())

    var engine: TagMutationEngine {
        let status = TagMutationIO.Status(identity: .init(device: 1, inode: 10, type: UInt16(S_IFREG),
            birthSeconds: 1, birthNanoseconds: 0, generation: 1), links: 1)
        return TagMutationEngine(policy: TagMetadataReadPolicy(
            location: { _ in .init(isDirectory: true, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: false) },
            physicalURL: { $0 }, tagNames: { _ in
                Issue.record("Descriptor preparation must not use tagNames.")
                throw TagMutationFailure.unavailableMetadata
            }), io: TagMutationIO(open: { url in
                self.state.withLock { state in
                    let fd = state.nextFD
                    state.nextFD += 1
                    state.descriptors[fd] = url
                    return fd
                }
            }, close: { fd in
                self.state.withLock { _ = $0.descriptors.removeValue(forKey: fd) }
            }, status: { _ in status }, pathStatus: { _ in status }, read: { fd in
                try self.state.withLock { state in
                    let url = state.descriptors[fd]!
                    if state.unverifiedWrites.contains(url), state.writes.filter({ $0 == url }).count >= (state.unverifiedAfter[url] ?? 1) {
                        throw POSIXError(.EIO)
                    }
                    return state.raw[url] ?? .absent
                }
            }, write: { fd, _, raw in
                try self.state.withLock { state in
                    let url = state.descriptors[fd]!
                    if state.failedWrites.contains(url) { throw POSIXError(.EACCES) }
                    state.raw[url] = raw
                    state.writes.append(url)
                    if state.cancelAfterWrite { state.cancelled = true }
                }
            }), recognizedRoots: [])
    }

    func seed(_ url: URL, _ tags: [FileTag]) throws {
        let raw = FileTags.RawAttribute.present(try FileTags.encode(tags))
        state.withLock { $0.raw[url] = raw }
    }

    func tags(_ url: URL) throws -> [FileTag] {
        let raw = state.withLock { $0.raw[url] ?? .absent }
        switch raw {
        case .absent: return []
        case .present(let data): return try FileTags.decode(data)
        }
    }
}

private actor CommandPreparationBarrier {
    private var arrived = false
    private var released = false
    private var arrival: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?
    func pause() async {
        arrived = true
        arrival?.resume(); arrival = nil
        if !released { await withCheckedContinuation { releaseWaiter = $0 } }
    }
    func wait() async {
        if !arrived { await withCheckedContinuation { arrival = $0 } }
    }
    func release() {
        released = true
        releaseWaiter?.resume(); releaseWaiter = nil
    }
}

@MainActor
private func withTagCommandFixture(_ memory: CommandTagMemory,
                                   preparation: ExplorerApp.TagPreparation? = nil,
                                   _ body: @MainActor (DetailsWidthFixture) async throws -> Void) async throws {
    // Tag discovery updates menus; isolate the process menu as well as the shared fixture globals.
    let previousMenu = NSApplication.shared.mainMenu
    NSApp.mainMenu = nil
    let fixture: DetailsWidthFixture
    do { fixture = try DetailsWidthFixture(tagEngine: memory.engine, prepareTagEdit: preparation) }
    catch { NSApp.mainMenu = previousMenu; throw error }
    @MainActor func cleanup() async {
        for host in NSApp.windows.compactMap({ $0.windowController as? FilePropertiesWindowController })
            where host.properties.url.path.hasPrefix(fixture.root.path + "/") {
            host.properties.cancelOperations()
            host.window?.contentViewController = nil
            host.close()
        }
        await fixture.cleanup()
        NSApp.mainMenu = previousMenu
    }
    do { try await body(fixture) }
    catch { await cleanup(); throw error }
    await cleanup()
    #expect(memory.state.withLock { $0.descriptors.isEmpty })
}

@MainActor
private func commandPanes(_ fixture: DetailsWidthFixture) async throws -> (ExplorerWindow, [FileEntry], [FileEntry]) {
    let first = try fixture.entries(in: fixture.root.appendingPathComponent("Primary"))
    let second = try fixture.entries(in: fixture.root.appendingPathComponent("Companion"))
    let read: DirectoryReadOperation = { folder, _, receive in
        await receive(DirectorySnapshot(entries: folder == first[0].url.deletingLastPathComponent() ? first : second,
            finished: true, skipped: 0))
    }
    let owner = fixture.window(commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) }, readDirectory: read)
    owner.navigate(first[0].url.deletingLastPathComponent())
    await owner.listingTask?.value
    owner.openCompanion(.folder(second[0].url.deletingLastPathComponent()), readDirectory: read)
    owner.companion?.address.readFolders = { _, _ in [] }
    await owner.companion?.task?.value
    await owner.gitTask?.value
    await owner.companion?.gitTask?.value
    owner.browser.select(urls: [first[0].url])
    owner.companion?.browser.select(urls: [second[0].url])
    owner.secondaryIsActive = false
    return (owner, first, second)
}

@MainActor
private func commandTagViews(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { commandTagViews($0) }
}

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct TagMutationCommandTests {
    @Test func commonEditsAndToggleUseLiveSnapshotsWithExactNamesAndColors() async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let urls = ["first", "second"].map { fixture.root.appendingPathComponent($0) }
            try memory.seed(urls[0], [FileTag("Shared", color: 4), FileTag("東京, é", color: 2)])
            try memory.seed(urls[1], [FileTag("Shared", color: 4), FileTag("Other", color: 6)])
            let session = try await fixture.application.prepareTagEdit(urls, [fixture.root], [])
            #expect(session.commonTags == [FileTag("Shared", color: 4)])
            let changes = session.replacingCommonTags([" New ", "東京, é"], knownTags: [FileTag("New", color: 7)])
            #expect(changes[0].replacement == [FileTag("New", color: 7), FileTag("東京, é", color: 2)])
            #expect(changes[1].replacement == [FileTag("Other", color: 6), FileTag("New", color: 7), FileTag("東京, é")])
            #expect(session.toggling(FileTag("Shared")).map(\.replacement) == [[FileTag("東京, é", color: 2)], [FileTag("Other", color: 6)]])
            #expect(memory.state.withLock { $0.writes.isEmpty })
        }
    }

    @Test(arguments: [false, true])
    func saveKeepsOriginalPaneEvenWhenOtherPaneBecomesActive(_ secondary: Bool) async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let (owner, first, second) = try await commandPanes(fixture)
            let url = secondary ? second[0].url : first[0].url
            try memory.seed(url, [FileTag("Live", color: 4)])
            owner.secondaryIsActive = secondary
            var editor: NSAlert?
            var save: (@MainActor (NSApplication.ModalResponse) -> Void)?
            owner.fileCommandSheet = { alert, _, completion in editor = alert; save = completion }
            owner.editTags(nil)
            await owner.drainTagPreparation()
            let field = try #require(editor?.accessoryView as? NSTokenField)
            #expect(field.objectValue as? [String] == ["Live"])
            owner.secondaryIsActive = !secondary
            field.objectValue = ["Saved"]
            let completion = try #require(save)
            completion(.alertFirstButtonReturn)
            await fixture.application.operationTask?.value
            #expect(memory.state.withLock { $0.writes } == [url])
            #expect(try memory.tags(url) == [FileTag("Saved")])
            #expect(fixture.application.undoStack.last?.first?.tagReceipt?.snapshot.logicalURL == url)
            owner.undoOperation(nil)
            await fixture.application.operationTask?.value
            #expect(try memory.tags(url) == [FileTag("Live", color: 4)])
            #expect(fixture.application.undoStack.isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func toggleUsesPreparedLiveTagsInsteadOfEntryCache(_ secondary: Bool) async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let (owner, first, second) = try await commandPanes(fixture)
            owner.secondaryIsActive = secondary
            let url = secondary ? second[0].url : first[0].url
            try memory.seed(url, [FileTag("Live Toggle", color: 4)])
            #expect(owner.commandSelection.first?.tags.isEmpty == true)
            let item = NSMenuItem(title: "Live Toggle", action: nil, keyEquivalent: "")
            item.representedObject = FileTag("Live Toggle", color: 4)
            owner.toggleTag(item)
            await owner.drainTagPreparation()
            await fixture.application.operationTask?.value
            #expect(try memory.tags(url).isEmpty)
            #expect(memory.state.withLock { $0.writes } == [url])
        }
    }

    @Test(arguments: [false, true])
    func staleSaveCannotWriteAfterOriginSelectionChanges(_ secondary: Bool) async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let (owner, first, second) = try await commandPanes(fixture)
            owner.secondaryIsActive = secondary
            var save: (@MainActor (NSApplication.ModalResponse) -> Void)?
            owner.fileCommandSheet = { _, _, completion in save = completion }
            owner.editTags(nil)
            await owner.drainTagPreparation()
            let browser = try #require(secondary ? owner.companion?.browser : owner.browser)
            browser.select(urls: [secondary ? second[1].url : first[1].url])
            let completion = try #require(save)
            completion(.alertFirstButtonReturn)
            #expect(!fixture.application.isOperating)
            #expect(memory.state.withLock { $0.writes.isEmpty })
        }
    }

    @Test func stalePreparationCannotPresentEditor() async throws {
        let memory = CommandTagMemory()
        let barrier = CommandPreparationBarrier()
        let engine = memory.engine
        try await withTagCommandFixture(memory, preparation: { urls, roots, exclusions in
            let scope = try await engine.captureScope(roots: roots, excludedRoots: exclusions)
            var snapshots: [FileTags.Snapshot] = []
            for url in urls { snapshots.append(try await engine.snapshot(url, in: scope)) }
            await barrier.pause()
            return TagEditSession(scope: scope, snapshots: snapshots)
        }) { fixture in
            let (owner, _, _) = try await commandPanes(fixture)
            var presentations = 0
            owner.fileCommandSheet = { _, _, _ in presentations += 1 }
            try #require(owner.captureTagEditOrigin() != nil)
            owner.editTags(nil)
            await barrier.wait()
            owner.showHome()
            await barrier.release()
            await owner.drainTagPreparation()
            #expect(presentations == 0)
            #expect(memory.state.withLock { $0.writes.isEmpty })
        }
    }

    @Test func acceptedOperationKeepsTargetsAfterNavigation() async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let (owner, first, _) = try await commandPanes(fixture)
            let origin = try #require(owner.captureTagEditOrigin())
            let session = try await fixture.application.prepareTagEdit(origin.selectedURLs, [origin.root], [])
            var delivered = false
            #expect(fixture.application.applyTagEdit(session, changes: session.toggling(FileTag("Accepted"))) { _ in
                if origin.isCurrent() { delivered = true }
            })
            owner.showHome()
            await fixture.application.operationTask?.value
            #expect(memory.state.withLock { $0.writes } == [first[0].url])
            #expect(!delivered)
            #expect(fixture.application.undoStack.last?.first?.tagReceipt?.verified == true)
        }
    }

    @Test func partialOutcomesStoreVerifiedAndQuarantinedReceiptsBeforeDelivery() async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let urls = ["verified", "uncertain", "denied"].map { fixture.root.appendingPathComponent($0) }
            let session = try await fixture.application.prepareTagEdit(urls, [fixture.root], [])
            memory.state.withLock { $0.unverifiedWrites.insert(urls[1]); $0.failedWrites.insert(urls[2]) }
            var message: String?
            let changes = zip(session.snapshots, ["Confirmed", "Unconfirmed", "Denied"]).map {
                TagChange(snapshot: $0.0, replacement: [FileTag($0.1)])
            }
            #expect(fixture.application.applyTagEdit(session, changes: changes) { outcome in
                message = outcome
                #expect(fixture.application.undoStack.flatMap { $0 }.count == 1)
                #expect(fixture.application.quarantinedTagUndo.count == 1)
            })
            await fixture.application.operationTask?.value
            #expect(fixture.application.tagOutcomes.last?.tagResults?.map(\.outcome) == [.changed, .writeSucceededUnverified, .failedBeforeWrite])
            #expect(message?.contains("could not be verified") == true)
            #expect(fixture.application.undoStack.flatMap { $0 }.allSatisfy { $0.tagReceipt?.verified == true })
            #expect(fixture.application.quarantinedTagUndo.first?.tagReceipt?.verified == false)
            #expect(UserDefaults.standard.stringArray(forKey: "tagNames") == ["Confirmed"])
        }
    }

    @Test func alertsUseHumanOutcomesWhileRawDiagnosticsStayInRetainedResults() {
        let uncertain = TagMutationResult(outcome: .writeSucceededUnverified, receipt: nil, message: "changedAttribute")
        let conflict = TagMutationResult(outcome: .rejectedConflict, receipt: nil, message: "changedIdentity")
        #expect(tagEditOutcomeMessage(uncertain).contains("could not be verified"))
        #expect(tagEditOutcomeMessage(uncertain).contains("Undo was held"))
        #expect(!tagEditOutcomeMessage(uncertain).contains("writeSucceededUnverified"))
        #expect(!tagEditOutcomeMessage(uncertain).contains("changedAttribute"))
        #expect(!tagEditOutcomeMessage(conflict).contains("rejectedConflict"))
        #expect(!tagEditOutcomeMessage(conflict).contains("changedIdentity"))
        #expect(conflict.message == "changedIdentity")
    }

    @Test func journalFailureStillRetainsSuccessfulReceipt() async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let session = try await fixture.application.prepareTagEdit([fixture.root.appendingPathComponent("item")], [fixture.root], [])
            let operations = FileOperations(tagEngine: memory.engine, tagJournal: { _ in
                try memory.state.withLock { state in
                    state.journalCalls += 1
                    if state.journalCalls > 1 { throw POSIXError(.EIO) }
                }
            })
            let changes = session.toggling(FileTag("Saved"))
            let result = try await operations.mutateTags(changes, in: session.scope)
            let message = fixture.application.retainTagOutcome(result, changes: changes)
            #expect(message?.contains("Operation history could not be saved") == true)
            #expect(fixture.application.undoStack.last?.first?.tagReceipt?.verified == true)
            #expect(result.persistenceError != nil)
        }
    }

    @Test func cancelledAndPartialUndoRetainsUnattemptedAndConflictActions() async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let urls = ["first", "second", "third"].map { fixture.root.appendingPathComponent($0) }
            let session = try await fixture.application.prepareTagEdit(urls, [fixture.root], [])
            let changes = session.toggling(FileTag("Written"))
            let result = try await fixture.application.operations.mutateTags(changes, in: session.scope)
            _ = fixture.application.retainTagOutcome(result, changes: changes)
            try memory.seed(urls[1], [FileTag("External")])
            let partial = try await fixture.application.operations.undoTags(result.undo)
            fixture.application.retainTagUndoOutcome(partial)
            #expect(partial.consumed.count == 2)
            #expect(fixture.application.undoStack.last?.compactMap { $0.tagReceipt?.snapshot.logicalURL } == [urls[1]])
            #expect(try memory.tags(urls[1]) == [FileTag("External")])
            let cancelled = try await fixture.application.operations.undoTags(try #require(fixture.application.undoStack.last), isCancelled: { true })
            fixture.application.retainTagUndoOutcome(cancelled)
            #expect(cancelled.consumed.isEmpty && cancelled.remaining.count == 1)
            #expect(fixture.application.undoStack.count == 1)
        }
    }

    @Test func cancellationAfterOneWriteKeepsReceiptAndUnattemptedUndo() async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let urls = ["first", "second"].map { fixture.root.appendingPathComponent($0) }
            let session = try await fixture.application.prepareTagEdit(urls, [fixture.root], [])
            let changes = session.toggling(FileTag("Written"))
            let result = try await fixture.application.operations.mutateTags(changes, in: session.scope)
            _ = fixture.application.retainTagOutcome(result, changes: changes)
            memory.state.withLock { $0.cancelAfterWrite = true }
            let undo = try await fixture.application.operations.undoTags(result.undo, isCancelled: { memory.state.withLock { $0.cancelled } })
            fixture.application.retainTagUndoOutcome(undo)
            #expect(undo.consumed.count == 1 && undo.remaining.count == 1)
            #expect(fixture.application.undoStack.last?.first?.tagReceipt?.snapshot.logicalURL == urls[0])
        }
    }

    @Test func tagUndoFromHomeUsesRetainedReceiptAndReportsCompletion() async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let (owner, first, _) = try await commandPanes(fixture)
            let session = try await fixture.application.prepareTagEdit([first[0].url], [first[0].url.deletingLastPathComponent()], [])
            let changes = session.toggling(FileTag("Written"))
            let forward = try await fixture.application.operations.mutateTags(changes, in: session.scope)
            _ = fixture.application.retainTagOutcome(forward, changes: changes)
            owner.showHome()
            owner.undoOperation(nil)
            await fixture.application.operationTask?.value
            #expect(fixture.application.undoStack.isEmpty)
            #expect(try memory.tags(first[0].url).isEmpty)
            #expect(owner.browser.status.stringValue == "Tag Undo finished.")
        }
    }

    @Test func unverifiedUndoLeavesQuarantineWithoutReplayableAction() async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let url = fixture.root.appendingPathComponent("uncertain-undo")
            let session = try await fixture.application.prepareTagEdit([url], [fixture.root], [])
            let changes = session.toggling(FileTag("Written"))
            let forward = try await fixture.application.operations.mutateTags(changes, in: session.scope)
            _ = fixture.application.retainTagOutcome(forward, changes: changes)
            memory.state.withLock { $0.unverifiedWrites.insert(url); $0.unverifiedAfter[url] = 2 }
            let undo = try await fixture.application.operations.undoTags(forward.undo)
            fixture.application.retainTagUndoOutcome(undo)
            #expect(undo.results.map(\.outcome) == [.writeSucceededUnverified])
            #expect(fixture.application.undoStack.isEmpty)
            #expect(fixture.application.quarantinedTagUndo.count == 1)
            #expect(fixture.application.quarantinedTagUndo.first?.tagReceipt?.verified == false)
            #expect(memory.state.withLock { $0.writes.count } == 2)
        }
    }

    @Test func forwardCancellationRetainsCompletedReceiptBeforeReportingRemainingItems() async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let urls = ["first", "second"].map { fixture.root.appendingPathComponent($0) }
            let session = try await fixture.application.prepareTagEdit(urls, [fixture.root], [])
            memory.state.withLock { $0.cancelAfterWrite = true }
            let changes = session.toggling(FileTag("Written"))
            let result = try await fixture.application.operations.mutateTags(changes, in: session.scope,
                isCancelled: { memory.state.withLock { $0.cancelled } })
            let message = fixture.application.retainTagOutcome(result, changes: changes)
            #expect(result.tagResults?.map(\.outcome) == [.changed, .cancelledBeforeWrite])
            #expect(fixture.application.undoStack.last?.count == 1)
            #expect(message?.contains("Cancelled before") == true)
            #expect(memory.state.withLock { $0.writes } == [urls[0]])
        }
    }

    @Test(arguments: [false, true])
    func originRejectsPaneOrWindowRebindingAndClose(_ secondary: Bool) async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let (owner, _, _) = try await commandPanes(fixture)
            owner.secondaryIsActive = secondary
            let origin = try #require(owner.captureTagEditOrigin())
            #expect(origin.isCurrent())
            let window = owner.window
            owner.window = nil
            #expect(!origin.isCurrent())
            owner.window = window
            if secondary {
                let pane = owner.companion
                owner.companion = nil
                #expect(!origin.isCurrent())
                owner.companion = pane
            }
            owner.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            await owner.drainTagPreparation()
            #expect(!origin.isCurrent())
            #expect(memory.state.withLock { $0.writes.isEmpty })
        }
    }

    @Test(arguments: [false, true])
    func propertiesUsesPreparedSnapshotAndApplicationOperation(_ secondary: Bool) async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let (owner, first, second) = try await commandPanes(fixture)
            owner.secondaryIsActive = secondary
            let url = secondary ? second[0].url : first[0].url
            try memory.seed(url, [FileTag("Descriptor", color: 2)])
            owner.showProperties(nil)
            await owner.drainTagPreparation()
            let host = try #require(NSApp.windows.compactMap { $0.windowController as? FilePropertiesWindowController }.first { $0.properties.url == url })
            defer { host.properties.cancelOperations(); host.close() }
            let field = try #require(commandTagViews(host.properties.view).compactMap { $0 as? NSTokenField }.first)
            #expect(field.objectValue as? [String] == ["Descriptor"])
            field.objectValue = ["Applied"]
            host.properties.applyTags()
            #expect(fixture.application.isOperating)
            await fixture.application.operationTask?.value
            #expect(try memory.tags(url) == [FileTag("Applied")])
            #expect(fixture.application.undoStack.last?.first?.tagReceipt?.snapshot.logicalURL == url)
        }
    }

    @Test func standalonePropertiesAndStaleApplyNeverWrite() async throws {
        let memory = CommandTagMemory()
        try await withTagCommandFixture(memory) { fixture in
            let (owner, first, _) = try await commandPanes(fixture)
            let standalone = FileProperties(url: first[0].url)
            defer { standalone.cancelOperations() }
            standalone.loadViewIfNeeded()
            let field = try #require(commandTagViews(standalone.view).compactMap { $0 as? NSTokenField }.first)
            #expect(!field.isEnabled)
            standalone.applyTags()
            owner.showProperties(nil)
            await owner.drainTagPreparation()
            let host = try #require(NSApp.windows.compactMap { $0.windowController as? FilePropertiesWindowController }.first { $0.properties.url == first[0].url })
            defer { host.properties.cancelOperations(); host.close() }
            owner.browser.select(urls: [first[1].url])
            host.properties.applyTags()
            #expect(memory.state.withLock { $0.writes.isEmpty })
            #expect(!fixture.application.isOperating)
        }
    }
}
}
