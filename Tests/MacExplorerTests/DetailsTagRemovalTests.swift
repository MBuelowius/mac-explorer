import AppKit
import Darwin
import Synchronization
import Testing
@testable import ExplorerCore
@testable import MacExplorer

private final class RemovalTagMemory: Sendable {
    struct State: Sendable {
        var raw: [URL: FileTags.RawAttribute] = [:]
        var descriptors: [Int32: URL] = [:]
        var nextFD: Int32 = 10
        var writes: [URL] = []
        var failWrite = false
        var unverified = false
        var conflict = false
        var pauseMutation = false
    }
    let state = Mutex(State())
    let mutationBarrier: RemovalPreparationBarrier?
    init(mutationBarrier: RemovalPreparationBarrier? = nil) { self.mutationBarrier = mutationBarrier }
    var engine: TagMutationEngine {
        let status = TagMutationIO.Status(identity: .init(device: 1, inode: 10, type: UInt16(S_IFREG),
            birthSeconds: 1, birthNanoseconds: 0, generation: 1), links: 1)
        return TagMutationEngine(policy: TagMetadataReadPolicy(
            location: { _ in
                if self.state.withLock({ $0.pauseMutation }) { await self.mutationBarrier?.pause() }
                return .init(isDirectory: true, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: false)
            },
            physicalURL: { $0 }, tagNames: { _ in
                Issue.record("Removal must prepare descriptor snapshots, not query tags.")
                throw TagMutationFailure.unavailableMetadata
            }), io: TagMutationIO(open: { url in
                self.state.withLock { state in
                    let fd = state.nextFD
                    state.nextFD += 1
                    state.descriptors[fd] = url
                    return fd
                }
            }, close: { fd in self.state.withLock { _ = $0.descriptors.removeValue(forKey: fd) } },
            status: { _ in status }, pathStatus: { _ in status }, read: { fd in
                try self.state.withLock { state in
                    let url = state.descriptors[fd]!
                    if state.unverified && state.writes.contains(url) { throw POSIXError(.EIO) }
                    if state.conflict { return .absent }
                    return state.raw[url] ?? .absent
                }
            }, write: { fd, _, raw in
                try self.state.withLock { state in
                    if state.failWrite { throw POSIXError(.EACCES) }
                    let url = state.descriptors[fd]!
                    state.raw[url] = raw
                    state.writes.append(url)
                }
            }), recognizedRoots: [])
    }

    func seed(_ url: URL, strings: [String]) throws {
        let raw = FileTags.RawAttribute.present(try PropertyListSerialization.data(
            fromPropertyList: strings, format: .binary, options: 0))
        state.withLock { $0.raw[url] = raw }
    }
    func strings(_ url: URL) throws -> [String] {
        let raw = state.withLock { $0.raw[url] ?? .absent }
        guard case .present(let data) = raw else { return [] }
        return try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String])
    }
}

private actor RemovalPreparationBarrier {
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

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct DetailsTagRemovalTests {
    private func withFixture(_ memory: RemovalTagMemory, preparation: ExplorerApp.TagPreparation? = nil,
                             _ body: @MainActor (DetailsWidthFixture) async throws -> Void) async throws {
        let previousMenu = NSApplication.shared.mainMenu
        NSApp.mainMenu = nil
        let fixture: DetailsWidthFixture
        do { fixture = try DetailsWidthFixture(tagEngine: memory.engine, prepareTagEdit: preparation) }
        catch { NSApp.mainMenu = previousMenu; throw error }
        do { try await body(fixture) }
        catch { await fixture.cleanup(); NSApp.mainMenu = previousMenu; throw error }
        await fixture.cleanup()
        NSApp.mainMenu = previousMenu
        #expect(memory.state.withLock { $0.descriptors.isEmpty })
    }

    private func panes(_ fixture: DetailsWidthFixture, name: String = "Clicked") async throws
        -> (ExplorerWindow, CompanionPane, [FileEntry], [FileEntry]) {
        func entries(_ folder: URL) throws -> [FileEntry] {
            let files = try fixture.entries(in: folder)
            let raw = try PropertyListSerialization.data(fromPropertyList: [name + "\n4", "Cached only\n2"], format: .binary, options: 0)
            for file in files {
                let result = raw.withUnsafeBytes {
                    setxattr(file.url.path, FileTags.attribute, $0.baseAddress, raw.count, 0, XATTR_NOFOLLOW)
                }
                guard result == 0 else { throw POSIXError(.EIO) }
            }
            return try files.map { try FileEntry(url: $0.url) }
        }
        let first = try entries(fixture.root.appendingPathComponent("Primary"))
        let second = try entries(fixture.root.appendingPathComponent("Companion"))
        let read: DirectoryReadOperation = { folder, _, receive in
            await receive(DirectorySnapshot(entries: folder == first[0].url.deletingLastPathComponent() ? first : second,
                finished: true, skipped: 0))
        }
        let owner = fixture.window(commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) }, readDirectory: read)
        owner.navigate(first[0].url.deletingLastPathComponent())
        await owner.listingTask?.value
        owner.openCompanion(.folder(second[0].url.deletingLastPathComponent()), readDirectory: read)
        let pane = try #require(owner.companion)
        pane.address.readFolders = { _, _ in [] }
        await pane.task?.value
        await owner.gitTask?.value
        await pane.gitTask?.value
        for browser in [owner.browser, pane.browser] {
            browser.editDetailsColumn(.tags, visible: true)
            browser.acceptDetailsWidths(["tags": 800])
            browser.select(urls: [browser.entries[0].url])
        }
        return (owner, pane, first, second)
    }

    private func cell(_ browser: FileBrowser, row: Int = 1) throws -> DetailsTagCell {
        let column = try #require(browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "tags" })
        browser.table.scrollRowToVisible(row)
        browser.table.layoutSubtreeIfNeeded()
        let cell = try #require(browser.table.view(atColumn: column, row: row, makeIfNecessary: true) as? DetailsTagCell)
        cell.layoutSubtreeIfNeeded()
        return cell
    }
    private func removeButton(_ cell: DetailsTagCell) throws -> NSButton {
        try #require(cell.subviews.first?.subviews.compactMap { $0 as? NSButton }.first)
    }
    private func deliver(_ button: NSButton) throws {
        let action = try #require(button.action)
        #expect(button.sendAction(action, to: button.target))
    }
    private func text(_ view: NSView) -> [String] {
        ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap { text($0) }
    }

    @Test(arguments: [false, true], ["Team Work", " Work ", "A \"quoted\" tag", "one,two", "東京 é"])
    func unselectedRowUsesOwningPaneAndFreshLosslessSnapshot(_ secondary: Bool, _ name: String) async throws {
        let memory = RemovalTagMemory()
        try await withFixture(memory) { fixture in
            let (owner, pane, first, second) = try await panes(fixture, name: name)
            let browser = secondary ? pane.browser : owner.browser
            let url = (secondary ? second : first)[1].url
            let survivors = [" Fresh \n6", "Duplicate\n2", "Duplicate\n7", "東京\n3", "Odd suffix\nunknown"]
            try memory.seed(url, strings: [name + "\n4"] + survivors + [name + "\n1"])
            owner.secondaryIsActive = !secondary
            let active = owner.secondaryIsActive
            let selections = [owner.browser.selected, pane.browser.selected]
            let histories = [owner.history, pane.history]
            let options = [owner.options, pane.options]
            let queries = [owner.scopedTagSearch.state.request, pane.scopedTagSearch.state.request]
            owner.inspector.update(owner.commandSelection)
            owner.filePreview.updateSelection(owner.commandSelection)
            let inspector = text(owner.inspector.view), preview = text(owner.filePreview.view)
            let control = try removeButton(cell(browser))
            #expect(control.toolTip == "Remove tag “\(name)” from “\(url.lastPathComponent)”")
            #expect(control.accessibilityLabel() == control.toolTip)
            #expect(control.acceptsFirstResponder)
            #expect(owner.window?.makeFirstResponder(control) == true)
            try deliver(control)
            await owner.drainTagPreparation()
            await fixture.application.operationTask?.value
            await (secondary ? pane.task : owner.listingTask)?.value
            await owner.drainTagPreparation()
            #expect(memory.state.withLock { $0.writes } == [url])
            #expect(try memory.strings(url) == survivors)
            #expect([owner.browser.selected, pane.browser.selected] == selections)
            #expect([owner.history, pane.history] == histories)
            #expect([owner.options, pane.options] == options)
            #expect(owner.secondaryIsActive == active)
            #expect(owner.scopedTagSearch.state.request == queries[0])
            #expect(pane.scopedTagSearch.state.request == queries[1])
            #expect(text(owner.inspector.view) == inspector)
            #expect(text(owner.filePreview.view) == preview)
            let undo = try #require(fixture.application.undoStack.last)
            #expect(undo.count == 1 && undo[0].tagReceipt?.verified == true)
            #expect(undo[0].tagReceipt?.snapshot.logicalURL == url)
            let undone = try await fixture.application.operations.undoTags(undo)
            fixture.application.retainTagUndoOutcome(undone)
            #expect(try memory.strings(url) == [name + "\n4"] + survivors + [name + "\n1"])
            #expect(fixture.application.undoStack.isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func alreadyAbsentSkipsOperationAndAttributeWrite(_ secondary: Bool) async throws {
        let memory = RemovalTagMemory()
        try await withFixture(memory) { fixture in
            let (owner, pane, first, second) = try await panes(fixture)
            let url = (secondary ? second : first)[1].url
            try memory.seed(url, strings: ["Only fresh\n6", "Only fresh\n2"])
            let control = try removeButton(cell(secondary ? pane.browser : owner.browser))
            try deliver(control)
            await owner.drainTagPreparation()
            await (secondary ? pane.task : owner.listingTask)?.value
            await owner.drainTagPreparation()
            #expect((secondary ? pane.browser : owner.browser).status.stringValue == "Tag already absent.")
            #expect(memory.state.withLock { $0.writes.isEmpty })
            #expect(try memory.strings(url) == ["Only fresh\n6", "Only fresh\n2"])
            #expect(fixture.application.operationTask == nil)
            #expect(fixture.application.undoStack.isEmpty && fixture.application.tagOutcomes.isEmpty)
        }
    }

    @Test(arguments: [false, true], ["binding", "detached", "entry", "listing", "navigation", "selection", "closed", "stopped", "window", "replaced", "superseded"])
    func preparationRechecksCapturedRowAndOwner(_ secondary: Bool, _ invalidation: String) async throws {
        let memory = RemovalTagMemory()
        let barrier = RemovalPreparationBarrier()
        let engine = memory.engine
        try await withFixture(memory, preparation: { urls, roots, exclusions in
            let scope = try await engine.captureScope(roots: roots, excludedRoots: exclusions)
            var snapshots: [FileTags.Snapshot] = []
            for url in urls { snapshots.append(try await engine.snapshot(url, in: scope)) }
            await barrier.pause()
            return TagEditSession(scope: scope, snapshots: snapshots)
        }) { fixture in
            let (owner, pane, first, second) = try await panes(fixture)
            let browser = secondary ? pane.browser : owner.browser
            let url = (secondary ? second : first)[1].url
            try memory.seed(url, strings: ["Clicked\n4", "Keep\n2"])
            let rendered = try cell(browser)
            let control = try removeButton(rendered)
            try deliver(control)
            await barrier.wait()
            let originalWindow = owner.window
            switch invalidation {
            case "binding": rendered.configure(tags: [FileTag("Rebound")], font: .systemFont(ofSize: 13), rowHeight: 30)
            case "detached": rendered.removeFromSuperview()
            case "entry": browser.entries = browser.entries
            case "listing":
                if secondary { pane.refresh() } else { owner.refresh(nil) }
            case "navigation":
                if secondary { pane.navigate(.home) } else { owner.showHome() }
            case "selection": browser.select(urls: [url])
            case "closed": owner.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            case "stopped":
                if secondary { pane.stop() } else { browser.suspendFolderSurface() }
            case "window": owner.window = nil
            case "replaced":
                if secondary { owner.companion = nil } else { browser.entries = [] }
            case "superseded": owner.cancelTagPreparation()
            default: Issue.record("Unknown invalidation")
            }
            await barrier.release()
            await owner.drainTagPreparation()
            if invalidation == "window" { owner.window = originalWindow }
            if invalidation == "replaced", secondary { owner.companion = pane }
            #expect(memory.state.withLock { $0.writes.isEmpty })
            #expect(!fixture.application.isOperating && fixture.application.undoStack.isEmpty)
        }
    }

    @Test(arguments: [false, true], ["binding", "detached", "pending", "home", "search", "closed", "stopped"])
    func staleControlNeverStartsDescriptorPreparation(_ secondary: Bool, _ invalidation: String) async throws {
        let memory = RemovalTagMemory()
        let preparations = Mutex(0)
        try await withFixture(memory, preparation: { _, _, _ in
            preparations.withLock { $0 += 1 }
            throw TagMutationFailure.unavailableMetadata
        }) { fixture in
            let (owner, pane, _, _) = try await panes(fixture)
            owner.fileCommandSheet = { _, _, completion in completion(.alertFirstButtonReturn) }
            let browser = secondary ? pane.browser : owner.browser
            let rendered = try cell(browser)
            let control = try removeButton(rendered)
            switch invalidation {
            case "binding": rendered.configure(tags: [FileTag("Rebound")], font: .systemFont(ofSize: 13), rowHeight: 30)
            case "detached": rendered.removeFromSuperview()
            case "pending":
                if secondary { pane.refresh() } else { owner.refresh(nil) }
            case "home":
                if secondary { pane.navigate(.home) } else { owner.showHome() }
            case "search":
                var options = BrowseOptions()
                options.query = "Filtered"
                browser.acceptDetailsSearchContext(options)
            case "closed": owner.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            case "stopped":
                if secondary { pane.stop() } else { browser.suspendFolderSurface() }
            default: Issue.record("Unknown stale control")
            }
            try deliver(control)
            await owner.drainTagPreparation()
            #expect(preparations.withLock { $0 } == 0)
            #expect(memory.state.withLock { $0.writes.isEmpty && $0.descriptors.isEmpty })
            #expect(!fixture.application.isOperating)
        }
    }

    @Test func busyRejectionReportsRetryWithoutWriting() async throws {
        let memory = RemovalTagMemory()
        let operation = RemovalPreparationBarrier()
        try await withFixture(memory) { fixture in
            let (owner, _, first, _) = try await panes(fixture)
            try memory.seed(first[1].url, strings: ["Clicked\n4"])
            let control = try removeButton(cell(owner.browser))
            var messages: [String] = []
            owner.fileCommandSheet = { alert, _, completion in
                messages.append(alert.informativeText)
                completion(.alertFirstButtonReturn)
            }
            fixture.application.runOperation(refreshAll: false) { await operation.pause() }
            await operation.wait()
            do {
                try deliver(control)
                await owner.drainTagPreparation()
                #expect(messages.contains { $0.contains("Remove the tag again") })
                #expect(memory.state.withLock { $0.writes.isEmpty })
            } catch {
                await operation.release()
                await fixture.application.operationTask?.value
                throw error
            }
            await operation.release()
            await fixture.application.operationTask?.value
            try deliver(control)
            await owner.drainTagPreparation()
            await fixture.application.operationTask?.value
            #expect(memory.state.withLock { $0.writes } == [first[1].url])
        }
    }

    @Test(arguments: ["failed", "unverified", "conflict"])
    func operationOutcomesRetainReceiptsBeforeErrorPresentation(_ outcome: String) async throws {
        let memory = RemovalTagMemory()
        let barrier = RemovalPreparationBarrier()
        let engine = memory.engine
        try await withFixture(memory, preparation: { urls, roots, exclusions in
            let scope = try await engine.captureScope(roots: roots, excludedRoots: exclusions)
            var snapshots: [FileTags.Snapshot] = []
            for url in urls { snapshots.append(try await engine.snapshot(url, in: scope)) }
            await barrier.pause()
            return TagEditSession(scope: scope, snapshots: snapshots)
        }) { fixture in
            let (owner, _, first, _) = try await panes(fixture)
            try memory.seed(first[1].url, strings: ["Clicked\n4", "Keep\n6"])
            var presented = false
            let application = fixture.application
            owner.fileCommandSheet = { [weak application] _, _, completion in
                presented = true
                #expect(application?.tagOutcomes.count == 1)
                #expect(application?.quarantinedTagUndo.count == (outcome == "unverified" ? 1 : 0))
                completion(.alertFirstButtonReturn)
            }
            try deliver(removeButton(cell(owner.browser)))
            await barrier.wait()
            memory.state.withLock {
                $0.failWrite = outcome == "failed"
                $0.unverified = outcome == "unverified"
                $0.conflict = outcome == "conflict"
            }
            await barrier.release()
            await owner.drainTagPreparation()
            await fixture.application.operationTask?.value
            #expect(presented)
            let expected: TagMutationOutcome = outcome == "failed" ? .failedBeforeWrite : outcome == "conflict" ? .rejectedConflict : .writeSucceededUnverified
            #expect(fixture.application.tagOutcomes.last?.tagResults?.map(\.outcome) == [expected])
            #expect(fixture.application.undoStack.isEmpty)
            if outcome == "unverified" {
                #expect(fixture.application.quarantinedTagUndo.first?.tagReceipt?.verified == false)
            } else { #expect(fixture.application.quarantinedTagUndo.isEmpty) }
        }
    }

    @Test(arguments: [false, true], ["navigation", "close", "cancel"])
    func acceptedOperationKeepsCapturedTargetAndSuppressesStaleDelivery(_ secondary: Bool, _ action: String) async throws {
        let operation = RemovalPreparationBarrier()
        let memory = RemovalTagMemory(mutationBarrier: operation)
        let engine = memory.engine
        try await withFixture(memory, preparation: { urls, roots, exclusions in
            let scope = try await engine.captureScope(roots: roots, excludedRoots: exclusions)
            var snapshots: [FileTags.Snapshot] = []
            for url in urls { snapshots.append(try await engine.snapshot(url, in: scope)) }
            memory.state.withLock { $0.pauseMutation = true }
            return TagEditSession(scope: scope, snapshots: snapshots)
        }) { fixture in
            let (owner, pane, first, second) = try await panes(fixture)
            owner.fileCommandSheet = { _, _, completion in completion(.alertFirstButtonReturn) }
            let browser = secondary ? pane.browser : owner.browser
            let url = (secondary ? second : first)[1].url
            try memory.seed(url, strings: ["Clicked\n4", "Keep\n6"])
            try deliver(removeButton(cell(browser)))
            await owner.drainTagPreparation()
            await operation.wait()
            #expect(fixture.application.isOperating)
            switch action {
            case "navigation":
                if secondary { pane.navigate(.home) } else { owner.showHome() }
            case "close": owner.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            case "cancel": fixture.application.operationTask?.cancel()
            default: Issue.record("Unknown operation action")
            }
            let history = secondary ? pane.history : owner.history
            let selection = browser.selected
            browser.status.stringValue = "New presentation"
            await operation.release()
            await fixture.application.operationTask?.value
            #expect((secondary ? pane.history : owner.history) == history)
            #expect(browser.selected == selection)
            if action == "cancel" {
                #expect(memory.state.withLock { $0.writes.isEmpty })
                #expect(fixture.application.tagOutcomes.last?.tagResults?.map(\.outcome) == [.cancelledBeforeWrite])
                #expect(fixture.application.undoStack.isEmpty)
            } else {
                #expect(browser.status.stringValue == "New presentation")
                #expect(memory.state.withLock { $0.writes } == [url])
                #expect(fixture.application.undoStack.last?.first?.tagReceipt?.snapshot.logicalURL == url)
                #expect(fixture.application.undoStack.last?.first?.tagReceipt?.verified == true)
            }
        }
    }

    @Test(arguments: [false, true])
    func supersedingRemovalCancelsOldPreparationAndWritesOnlyOnce(_ secondary: Bool) async throws {
        let memory = RemovalTagMemory()
        let barrier = RemovalPreparationBarrier()
        let engine = memory.engine
        let requests = Mutex(0)
        try await withFixture(memory, preparation: { urls, roots, exclusions in
            let scope = try await engine.captureScope(roots: roots, excludedRoots: exclusions)
            var snapshots: [FileTags.Snapshot] = []
            for url in urls { snapshots.append(try await engine.snapshot(url, in: scope)) }
            let count = requests.withLock { $0 += 1; return $0 }
            if count == 1 { await barrier.pause() }
            return TagEditSession(scope: scope, snapshots: snapshots)
        }) { fixture in
            let (owner, pane, first, second) = try await panes(fixture)
            let url = (secondary ? second : first)[1].url
            try memory.seed(url, strings: ["Clicked\n4", "Keep\n2"])
            let control = try removeButton(cell(secondary ? pane.browser : owner.browser))
            try deliver(control)
            await barrier.wait()
            do { try deliver(control) }
            catch { await barrier.release(); await owner.drainTagPreparation(); throw error }
            await barrier.release()
            await owner.drainTagPreparation()
            await fixture.application.operationTask?.value
            #expect(requests.withLock { $0 } == 2)
            #expect(memory.state.withLock { $0.writes } == [url])
            #expect(fixture.application.undoStack.last?.count == 1)
        }
    }

    @Test(arguments: [false, true], ["changed", "disappeared"])
    func refreshNotifiesChangedSelectionWithoutActivatingOwner(_ secondary: Bool, _ change: String) async throws {
        let memory = RemovalTagMemory()
        try await withFixture(memory) { fixture in
            let (owner, pane, first, second) = try await panes(fixture)
            let browser = secondary ? pane.browser : owner.browser
            let entries = secondary ? second : first
            let folder = entries[0].url.deletingLastPathComponent()
            let control = try removeButton(cell(browser))
            #expect(owner.window?.makeFirstResponder(control) == true)
            owner.secondaryIsActive = !secondary
            let active = owner.secondaryIsActive
            let inspector = text(owner.inspector.view), preview = text(owner.filePreview.view)
            let original = browser.selectionChanged
            var deliveries: [[FileEntry]] = []
            browser.selectionChanged = { entries in
                deliveries.append(entries)
                original?(entries)
            }
            let unchanged = UUID()
            browser.preserveDetailsTagSelectionPresentation(for: unchanged)
            browser.display(entries, directory: folder, listingToken: unchanged)
            #expect(deliveries.isEmpty)
            var replacement = entries
            if change == "changed" {
                try FileTags.write([FileTag("Changed selection", color: 6)], to: entries[0].url)
                replacement[0] = try FileEntry(url: entries[0].url)
            } else { replacement.removeFirst() }
            let changed = UUID()
            browser.preserveDetailsTagSelectionPresentation(for: changed)
            browser.display(replacement, directory: folder, listingToken: changed)
            #expect(deliveries.count == 1)
            #expect(deliveries.first == (change == "changed" ? [replacement[0]] : []))
            #expect(owner.secondaryIsActive == active)
            #expect(text(owner.inspector.view) == inspector)
            #expect(text(owner.filePreview.view) == preview)
            #expect(!browser.isDeliveringDetailsTagRefresh)
        }
    }

    @Test(arguments: [false, true], [false, true])
    func partialRemovalRefreshRetainsAcceptedSelectionUntilFinished(_ secondary: Bool, _ missingAtFinish: Bool) async throws {
        let memory = RemovalTagMemory()
        let barrier = RemovalPreparationBarrier()
        try await withFixture(memory) { fixture in
            let (owner, pane, first, second) = try await panes(fixture)
            let browser = secondary ? pane.browser : owner.browser
            let entries = secondary ? second : first
            try memory.seed(entries[1].url, strings: ["Clicked\n4", "Keep\n2"])
            owner.secondaryIsActive = secondary
            owner.togglePreviewPane(nil)
            owner.inspector.update(owner.commandSelection)
            let inspector = text(owner.inspector.view), preview = text(owner.filePreview.view)
            var notifications: [[FileEntry]] = []
            let original = browser.selectionChanged
            browser.selectionChanged = { selection in notifications.append(selection); original?(selection) }
            let read: DirectoryReadOperation = { _, _, receive in
                await receive(DirectorySnapshot(entries: [entries[1]], finished: false, skipped: 0))
                await barrier.pause()
                await receive(DirectorySnapshot(entries: missingAtFinish ? [entries[1]] : entries, finished: true, skipped: 0))
            }
            if secondary { pane.readDirectory = read } else { owner.readDirectory = read }
            let control = try removeButton(cell(browser))
            try deliver(control)
            await owner.drainTagPreparation()
            await barrier.wait()
            #expect(browser.entries == entries)
            #expect(browser.selected == [entries[0]])
            #expect(notifications.isEmpty)
            #expect(text(owner.inspector.view) == inspector)
            #expect(text(owner.filePreview.view) == preview)
            #expect(owner.secondaryIsActive == secondary)
            await barrier.release()
            await fixture.application.operationTask?.value
            await (secondary ? pane.task : owner.listingTask)?.value
            await owner.drainTagPreparation()
            #expect(browser.selected == (missingAtFinish ? [] : [entries[0]]))
            #expect(notifications.count == (missingAtFinish ? 1 : 0))
            if missingAtFinish {
                #expect(text(owner.inspector.view).contains("Select an item"))
                #expect(text(owner.filePreview.view).contains("Select a file to preview"))
            } else {
                #expect(text(owner.inspector.view) == inspector)
                #expect(text(owner.filePreview.view) == preview)
            }
            #expect(owner.secondaryIsActive == secondary)
            #expect(memory.state.withLock { $0.writes } == [entries[1].url])
        }
    }

    @Test func nativeDescriptorRemovalRefreshesRowAndUndoRestoresOriginalBytes() async throws {
        let engine = TagMutationEngine(policy: .native, io: .native, recognizedRoots: [])
        let fixture = try DetailsWidthFixture(tagEngine: engine, prepareTagEdit: { urls, roots, _ in
            let scope = try await engine.captureScope(roots: roots, excludedRoots: [])
            var snapshots: [FileTags.Snapshot] = []
            for url in urls { snapshots.append(try await engine.snapshot(url, in: scope)) }
            return TagEditSession(scope: scope, snapshots: snapshots)
        })
        do {
            let folder = fixture.root.appendingPathComponent("Native", isDirectory: true)
            let files = try fixture.entries(in: folder)
            let target = files[1].url
            let values = ["Remove\n4", " Spaced survivor \n6", "Duplicate\n2", "Duplicate\n7"]
            let original = try PropertyListSerialization.data(fromPropertyList: values, format: .xml, options: 0)
            let written = original.withUnsafeBytes {
                setxattr(target.path, FileTags.attribute, $0.baseAddress, original.count, 0, XATTR_NOFOLLOW)
            }
            guard written == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            let scope = try await engine.captureScope(roots: [folder], excludedRoots: [])
            let owner = fixture.window(commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) })
            owner.navigate(folder)
            await owner.listingTask?.value
            owner.browser.editDetailsColumn(.tags, visible: true)
            owner.browser.acceptDetailsWidths(["tags": 800])
            owner.browser.select(urls: [files[0].url])
            let selected = owner.browser.selected.map(\.url)
            let row = try #require(owner.browser.entries.firstIndex { $0.url == target })
            let control = try removeButton(cell(owner.browser, row: row))
            try deliver(control)
            await owner.drainTagPreparation()
            await fixture.application.operationTask?.value
            await owner.listingTask?.value
            await owner.drainTagPreparation()
            let after = try await engine.snapshot(target, in: scope)
            guard case .present(let data) = after.raw else { throw CocoaError(.fileReadCorruptFile) }
            #expect(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String] == Array(values.dropFirst()))
            #expect(owner.browser.entries.first { $0.url == target }?.tags == [
                FileTag(" Spaced survivor ", color: 6), FileTag("Duplicate", color: 2), FileTag("Duplicate", color: 7)
            ])
            #expect(owner.browser.selected.map(\.url) == selected)
            #expect(fixture.application.undoStack.last?.first?.tagReceipt?.verified == true)
            let refreshedRow = try #require(owner.browser.entries.firstIndex { $0.url == target })
            let rendered = try cell(owner.browser, row: refreshedRow)
            #expect(!rendered.subviews.compactMap { $0 as? NSButton }.contains {
                $0.accessibilityLabel() == "Find tag “Remove” in this folder and subfolders"
            })
            owner.undoOperation(nil)
            await fixture.application.operationTask?.value
            await owner.listingTask?.value
            await owner.drainTagPreparation()
            #expect(try await engine.snapshot(target, in: scope).raw == .present(original))
            #expect(owner.browser.entries.first { $0.url == target }?.tags.first == FileTag("Remove", color: 4))
            #expect(owner.browser.selected.map(\.url) == selected)
            #expect(fixture.application.undoStack.isEmpty)
            #expect(fixture.application.tagUndoOutcomes.last?.consumed.count == 1)
        } catch {
            await fixture.cleanup()
            throw error
        }
        await fixture.cleanup()
    }

    @Test func removeHasSeparatePhysicalHitAreaAndGuardedAccessibility() throws {
        let parent = NSView(frame: NSRect(x: 0, y: 0, width: 800, height: 30))
        let rendered = DetailsTagCell(frame: parent.bounds)
        parent.addSubview(rendered)
        let tag = FileTag(String(repeating: "Long 東京 ", count: 40), color: 4)
        rendered.configure(tags: [tag], font: .systemFont(ofSize: 28), rowHeight: 30)
        var searched = 0, removed = 0
        rendered.bindActivation { _ in searched += 1 }
        rendered.bindRemoval(fileName: "Row.txt") { actual, current in
            #expect(actual == tag && current())
            removed += 1
        }
        rendered.layoutSubtreeIfNeeded()
        let chip = try #require(rendered.subviews.first as? NSButton)
        chip.layoutSubtreeIfNeeded()
        let control = try removeButton(rendered)
        let geometry = try #require(rendered.geometry)
        #expect(geometry.chipWidths[0] == 16 + geometry.glyphSize + 8 + 200 + DetailsTagLayout.chipGap + geometry.actionWidth)
        let label = try #require(chip.subviews.compactMap { $0 as? NSTextField }.first)
        #expect(label.font!.pointSize <= 24)
        #expect(label.frame.maxX + DetailsTagLayout.chipGap <= control.frame.minX)
        let removePoint = chip.convert(NSPoint(x: control.frame.midX, y: control.frame.midY), to: rendered)
        #expect(rendered.hitTest(removePoint) === control)
        let findPoint = chip.convert(NSPoint(x: label.frame.midX, y: label.frame.midY), to: rendered)
        #expect(rendered.hitTest(findPoint) === chip)
        #expect(control.isEnabled && !control.isHidden && control.acceptsFirstResponder)
        #expect(control.accessibilityPerformPress())
        #expect(removed == 1 && searched == 0)
        control.isEnabled = false
        #expect(!control.accessibilityPerformPress())
        try deliver(control)
        control.isEnabled = true
        control.isHidden = true
        #expect(!control.accessibilityPerformPress())
        try deliver(control)
        control.isHidden = false
        rendered.isHidden = true
        #expect(!control.accessibilityPerformPress())
        rendered.isHidden = false
        rendered.configure(tags: [tag], font: .systemFont(ofSize: 18), rowHeight: 24)
        try deliver(control)
        #expect(!control.accessibilityPerformPress())
        rendered.layoutSubtreeIfNeeded()
        let refreshed = try removeButton(rendered)
        #expect(refreshed.accessibilityPerformPress())
        #expect(removed == 2 && searched == 0)
        rendered.configure(tags: [], font: .systemFont(ofSize: 13), rowHeight: 30)
        try deliver(refreshed)
        #expect(removed == 2 && searched == 0)
    }
}
}
