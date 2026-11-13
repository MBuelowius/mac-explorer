import AppKit
import Darwin
import Synchronization
import Testing
@testable import ExplorerCore
@testable import MacExplorer

private final class PreviewEditPreparation: Sendable {
    struct Request: Equatable, Sendable {
        let urls: [URL]
        let roots: [URL]
        let exclusions: [URL]
    }
    let requests = Mutex<[Request]>([])
    let writes = Mutex(0)
    let liveTags = [FileTag("Live tag", color: 4)]

    var prepare: ExplorerApp.TagPreparation {
        { urls, roots, exclusions in
            self.requests.withLock { $0.append(Request(urls: urls, roots: roots, exclusions: exclusions)) }
            let identity = FileTags.Identity(device: 1, inode: 42, type: UInt16(S_IFREG),
                birthSeconds: 1, birthNanoseconds: 0, generation: 1)
            return TagEditSession(scope: TagMutationScope(
                roots: roots.map { .init(logical: $0, physical: $0) },
                exclusions: exclusions.map { .init(logical: $0, physical: $0) }, recognizedRoots: []),
                snapshots: urls.map { FileTags.Snapshot(logicalURL: $0, identity: identity,
                    raw: .absent, tags: self.liveTags) })
        }
    }

    var engine: TagMutationEngine {
        TagMutationEngine(policy: TagMetadataReadPolicy(
            location: { _ in throw TagMutationFailure.unavailableMetadata },
            physicalURL: { _ in throw TagMutationFailure.unavailableMetadata },
            tagNames: { _ in throw TagMutationFailure.unavailableMetadata }),
            io: TagMutationIO(open: { _ in
                Issue.record("Cancel must not open tag metadata")
                throw TagMutationFailure.unavailableMetadata
            }, close: { _ in }, status: { _ in throw TagMutationFailure.unavailableMetadata },
                pathStatus: { _ in throw TagMutationFailure.unavailableMetadata },
                read: { _ in throw TagMutationFailure.unavailableMetadata }, write: { _, _, _ in
                    self.writes.withLock { $0 += 1 }
                    Issue.record("Cancel must not write tags")
                    throw TagMutationFailure.unavailableMetadata
                }), recognizedRoots: [])
    }
}

@MainActor
private final class PreviewEditSheet {
    var alert: NSAlert?
    var parent: NSWindow?
    var responses: [NSApplication.ModalResponse] = []
    var waiter: CheckedContinuation<Void, Never>?

    func present(_ alert: NSAlert, parent: NSWindow,
                 completion: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        self.alert = alert
        self.parent = parent
        alert.beginSheetModal(for: parent) { [weak self] response in
            MainActor.assumeIsolated {
                completion(response)
                self?.responses.append(response)
                self?.waiter?.resume()
                self?.waiter = nil
            }
        }
    }

    func dismiss(_ action: () -> Void) async {
        await withCheckedContinuation { continuation in
            waiter = continuation
            action()
        }
    }

    func cleanup() async {
        if let alert, let parent = alert.window.sheetParent {
            await dismiss { parent.endSheet(alert.window, returnCode: .alertSecondButtonReturn) }
        }
        alert?.window.orderOut(nil)
    }
}

@MainActor
private final class PreviewEditContent {
    var availability = 0
    var made = 0
    var closed = 0
    var counts: [Int] { [availability, made, closed] }

    func make(_ url: URL, in container: NSView) -> QuickLookPreviewContent {
        made += 1
        let view = NSView()
        container.addSubview(view)
        return QuickLookPreviewContent(view: view) { self.closed += 1 }
    }
}

@MainActor
private func previewEditViews(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { previewEditViews($0) }
}

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1)), .enabled(if: ProcessInfo.processInfo.environment["MAC_EXPLORER_APPKIT_TEST_HOST"] == "1",
    "Requires the synchronous AppKit test host for native sheet lifecycle")) @MainActor
struct PreviewTagEditTests {
    // Files 37506839: InfoPane.xaml:423-458 exposes EditTags beside Properties;
    // UpdateTagsItems:571 supplies the selected item to the MIT FileTagsContextMenu.
    @Test(arguments: [false, true], FileBrowser.ViewMode.allCases)
    func previewEditPreparesCapturedItemAndCancelPreservesBothPanes(
        _ secondary: Bool, mode: FileBrowser.ViewMode
    ) async throws {
        let preparation = PreviewEditPreparation()
        let sheet = PreviewEditSheet()
        let fixture = try DetailsWidthFixture(tagEngine: preparation.engine, prepareTagEdit: preparation.prepare)
        var owner: ExplorerWindow?
        var galleries: [FileGalleryPreview] = []
        @MainActor func cleanup() async {
            await owner?.drainTagPreparation()
            await sheet.cleanup()
            owner?.cancelTagPreparation()
            await owner?.drainTagPreparation()
            if let owner {
                let searches = [owner.scopedTagSearch] + (owner.companion.map { [$0.scopedTagSearch] } ?? [])
                let queries = searches.compactMap(\.queryTask)
                let deliveries = searches.compactMap(\.deliveryTask)
                let queryOwners = searches.compactMap(\.queryOwner)
                let metadata = queryOwners.compactMap(\.pendingMetadataWork)
                for search in searches { fixture.track(search); search.stop() }
                for queryOwner in queryOwners { queryOwner.cancel() }
                for task in queries { task.cancel() }
                for task in deliveries + metadata { task.cancel() }
                for task in queries { _ = await task.result }
                for task in deliveries + metadata { await task.value }
            }
            for gallery in galleries { gallery.clearPreview() }
            owner?.filePreview.closePresentation()
            owner?.filePreview.clearPreview()
            await fixture.cleanup()
        }
        do {
            fixture.defaults.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
            let folders = try [fixture.folder("Primary"), fixture.folder("Companion")]
            let entries = folders.enumerated().map { index, folder in
                let url = folder.appendingPathComponent("Cached\(index).txt")
                return FileEntry(url: url, id: url.path, name: url.lastPathComponent,
                    isDirectory: false, isPackage: false, isSymbolicLink: false, isPlaceholder: false,
                    size: 128, modified: .distantPast, created: .distantPast,
                    kind: "Cached test file", typeIdentifier: "public.data", tags: [FileTag("Cached label", color: 6)])
            }
            let read: DirectoryReadOperation = { _, _, receive in
                await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
            }
            let controller = fixture.window(commitFactory: {
                GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
            }, readDirectory: read, gitReader: { _ in nil })
            owner = controller
            let preview = PreviewEditContent()
            let galleryContent = PreviewEditContent()
            controller.filePreview.availability = { _ in preview.availability += 1; return .local }
            controller.filePreview.makeContent = { preview.make($0, in: $1) }
            controller.fileCommandSheet = { sheet.present($0, parent: $1, completion: $2) }
            controller.scopedTagDirectoryPicker = { _, _ in Issue.record("Edit Tags must not open a directory picker") }
            try showPreviewEditFixture(controller, fixture: fixture)
            controller.browser.setAutomaticallyFitsDetailsColumns(false)
            controller.navigate(folders[0])
            await controller.listingTask?.value
            await controller.gitTask?.value
            controller.openCompanion(.folder(folders[1]), readDirectory: read)
            let pane = try #require(controller.companion)
            pane.address.readFolders = { _, _ in [] }
            pane.browser.setAutomaticallyFitsDetailsColumns(false)
            await pane.task?.value
            await pane.gitTask?.value
            for search in [controller.scopedTagSearch, pane.scopedTagSearch] {
                search.finderDispatch = { _ in Issue.record("Edit Tags must not dispatch to Finder") }
            }
            for browser in [controller.browser, pane.browser] {
                browser.viewMode = mode
                if mode == .gallery {
                    let gallery = try #require(previewEditViews(browser.view).compactMap { $0 as? FileGalleryPreview }.first)
                    gallery.availability = { _ in galleryContent.availability += 1; return .local }
                    gallery.makeContent = { galleryContent.make($0, in: $1) }
                    gallery.iconForFile = { _ in nil }
                    galleries.append(gallery)
                }
            }
            controller.browser.display([entries[0]], directory: folders[0])
            pane.browser.display([entries[1]], directory: folders[1])
            controller.browser.select(urls: [entries[0].url])
            pane.browser.select(urls: [entries[1].url])
            let primaryActivation = try #require(controller.search.searchField as? PaneSearchField)
            try #require(primaryActivation.activate != nil && pane.activate != nil)
            if secondary { primaryActivation.activate?(); pane.activate?() }
            else { pane.activate?(); primaryActivation.activate?() }
            let browser = secondary ? pane.browser : controller.browser
            let entry = entries[secondary ? 1 : 0]
            let folder = folders[secondary ? 1 : 0].standardizedFileURL
            browser.select(urls: [entry.url])
            fixture.defaults.set(true, forKey: "showPreviewPane")
            controller.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
            let previewItem = try #require(controller.splits.splitViewItems.first { $0.viewController === controller.filePreview })
            try #require(!previewItem.isCollapsed)
            try #require(controller.commandBrowser === browser)
            try #require(controller.commandSelection == [entry] && controller.inspector.entries == [entry])
            try #require(controller.commandRoute == .folder(folder))
            try #require(browser.acceptedColumnFolder == folder && !browser.showingHome && !browser.isSuspended)
            try #require(controller.browser.selected == [entries[0]] && pane.browser.selected == [entries[1]])
            try #require(controller.browser.viewMode == mode && pane.browser.viewMode == mode)
            let labels = previewEditViews(controller.filePreview.view).compactMap { $0 as? NSTextField }
                .filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.stringValue)
            try #require(labels.contains(entry.name))
            try #require(labels.contains { $0.contains("Location: \(entry.url.path)") && $0.contains("Tags:") })
            let buttons = previewEditViews(controller.filePreview.view).compactMap { $0 as? NSButton }
            try #require(buttons.contains { !$0.isHiddenOrHasHiddenAncestor && $0.title == "Show Properties" })
            try #require(buttons.contains {
                !$0.isHiddenOrHasHiddenAncestor && $0.title == "Cached label"
            })
            let origin = try #require(controller.captureTagEditOrigin())
            try #require(origin.isCurrent() && origin.targetURLs == [entry.url] && origin.root == folder)
            try #require(preparation.requests.withLock { $0.isEmpty })

            let histories = [controller.history, pane.history]
            let options = [controller.options, pane.options]
            let accepted = [controller.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder]
            let previewCounts = preview.counts
            let galleryCounts = galleryContent.counts
            // Intended baseline failure: require the actual Preview control before sheet admission.
            let edit = try #require(buttons.first {
                $0.title.localizedCaseInsensitiveContains("edit tags") ||
                ($0.accessibilityLabel() ?? "").localizedCaseInsensitiveContains("edit tags")
            }, "Preview must expose an Edit Tags button separate from Show Properties")
            try #require(!edit.isHiddenOrHasHiddenAncestor && edit.isEnabled)
            #expect(edit.accessibilityRole() == .button)
            try #require(edit.target != nil)
            let action = try #require(edit.action)
            try #require(edit.sendAction(action, to: edit.target))
            await controller.drainTagPreparation()
            #expect(preparation.requests.withLock { $0 } == [PreviewEditPreparation.Request(
                urls: [entry.url], roots: [folder], exclusions: origin.excludedRoots)])
            let alert = try #require(sheet.alert)
            let parent = try #require(controller.window)
            try #require(sheet.parent === parent && parent.attachedSheet === alert.window)
            try #require(alert.window.sheetParent === parent && alert.window.isSheet)
            #expect(alert.messageText == "Tags for \(entry.name)")
            let field = try #require(alert.accessoryView as? NSTokenField)
            #expect(field.objectValue as? [String] == preparation.liveTags.map(\.name))
            #expect(field.objectValue as? [String] != entry.tags.map(\.name))
            let cancel = try #require(alert.buttons.first { $0.title == "Cancel" })
            await sheet.dismiss { cancel.performClick(nil) }
            await controller.drainTagPreparation()
            await fixture.application.operationTask?.value
            #expect(sheet.responses == [.alertSecondButtonReturn])
            #expect(parent.attachedSheet == nil && parent.sheets.isEmpty && alert.window.sheetParent == nil)
            #expect(preparation.writes.withLock { $0 } == 0)
            #expect(!fixture.application.isOperating && fixture.application.operationTask == nil)
            #expect(fixture.application.undoStack.isEmpty)
            #expect([controller.history, pane.history] == histories)
            #expect([controller.options, pane.options] == options)
            #expect([controller.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder] == accepted)
            #expect(controller.browser.selected == [entries[0]] && pane.browser.selected == [entries[1]])
            #expect(controller.secondaryIsActive == secondary && controller.commandSelection == [entry])
            #expect(!previewItem.isCollapsed && preview.counts == previewCounts)
            #expect(galleryContent.counts == galleryCounts)
            #expect(previewEditViews(controller.filePreview.view).compactMap { $0 as? NSTextField }
                .filter { !$0.isHiddenOrHasHiddenAncestor }.map(\.stringValue) == labels)
            for search in [controller.scopedTagSearch, pane.scopedTagSearch] {
                #expect(search.state.request == nil && search.queryTask == nil)
            }
        } catch {
            await cleanup()
            throw error
        }
        await cleanup()
    }
}
}

private actor PreviewEditBarrier {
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
private struct PreviewEditContext {
    let fixture: DetailsWidthFixture
    let owner: ExplorerWindow
    let pane: CompanionPane
    let entries: [FileEntry]
    let listings: [ControlledWidthListing]
    let preparation: PreviewEditPreparation
    let sheet: PreviewEditSheet
    let content: PreviewEditContent
    let secondary: Bool
    var browser: FileBrowser { secondary ? pane.browser : owner.browser }
    var listing: ControlledWidthListing { listings[secondary ? 1 : 0] }
    var entry: FileEntry { entries[secondary ? 1 : 0] }

    func button() throws -> NSButton {
        try #require(previewEditViews(owner.filePreview.view).compactMap { $0 as? NSButton }
            .first { $0.title == "Edit Tags…" })
    }
    func activateOtherPane() {
        if secondary { (owner.search.searchField as? PaneSearchField)?.activate?() }
        else { pane.activate?() }
    }
}

@MainActor
private func withPreviewEditContext(
    secondary: Bool, barrier: PreviewEditBarrier? = nil,
    _ body: @MainActor (PreviewEditContext) async throws -> Void
) async throws {
    let preparation = PreviewEditPreparation()
    let prepare = preparation.prepare
    let fixture = try DetailsWidthFixture(tagEngine: preparation.engine, prepareTagEdit: { urls, roots, exclusions in
        let session = try await prepare(urls, roots, exclusions)
        await barrier?.pause()
        return session
    })
    let sheet = PreviewEditSheet()
    var controller: ExplorerWindow?
    @MainActor func cleanup() async {
        await barrier?.release()
        await controller?.drainTagPreparation()
        await sheet.cleanup()
        controller?.cancelTagPreparation()
        if let controller {
            let searches = [controller.scopedTagSearch] + (controller.companion.map { [$0.scopedTagSearch] } ?? [])
            let queries = searches.compactMap(\.queryTask)
            let deliveries = searches.compactMap(\.deliveryTask)
            let owners = searches.compactMap(\.queryOwner)
            let metadata = owners.compactMap(\.pendingMetadataWork)
            for search in searches { fixture.track(search); search.stop() }
            for owner in owners { owner.cancel() }
            for task in queries { task.cancel() }
            for task in deliveries + metadata { task.cancel() }
            for task in queries { _ = await task.result }
            for task in deliveries + metadata { await task.value }
            controller.filePreview.closePresentation()
            controller.filePreview.clearPreview()
        }
        await fixture.cleanup()
    }
    do {
        fixture.defaults.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
        let folders = try [fixture.folder("Edit primary"), fixture.folder("Edit companion")]
        let entries = folders.enumerated().map { index, folder in
            let url = folder.appendingPathComponent("Selected\(index).txt")
            return FileEntry(url: url, id: url.path, name: url.lastPathComponent,
                isDirectory: false, isPackage: false, isSymbolicLink: false, isPlaceholder: false,
                size: 12, modified: .distantPast, created: .distantPast,
                kind: "Cached fixture", typeIdentifier: "public.data", tags: [FileTag("Cached label", color: 6)])
        }
        let listings = [fixture.listing(), fixture.listing()]
        let owner = fixture.window(listing: listings[0], commitFactory: {
            GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
        }, gitReader: { _ in nil })
        controller = owner
        let content = PreviewEditContent()
        owner.filePreview.availability = { _ in content.availability += 1; return .local }
        owner.filePreview.makeContent = { content.make($0, in: $1) }
        owner.fileCommandSheet = { sheet.present($0, parent: $1, completion: $2) }
        owner.scopedTagDirectoryPicker = { _, _ in Issue.record("Editing must not choose a search directory") }
        try showPreviewEditFixture(owner, fixture: fixture)
        owner.browser.setAutomaticallyFitsDetailsColumns(false)
        owner.navigate(folders[0])
        let first = await listings[0].next()
        await first.deliver([entries[0]], finished: true)
        first.finish()
        await owner.listingTask?.value
        await owner.gitTask?.value
        owner.openCompanion(.folder(folders[1]), readDirectory: listings[1].operation)
        let pane = try #require(owner.companion)
        pane.address.readFolders = { _, _ in [] }
        pane.browser.setAutomaticallyFitsDetailsColumns(false)
        let second = await listings[1].next()
        await second.deliver([entries[1]], finished: true)
        second.finish()
        await pane.task?.value
        await pane.gitTask?.value
        for search in [owner.scopedTagSearch, pane.scopedTagSearch] {
            search.finderDispatch = { _ in Issue.record("Editing must not dispatch to Finder") }
        }
        owner.browser.select(urls: [entries[0].url])
        pane.browser.select(urls: [entries[1].url])
        if secondary { pane.activate?() }
        else { (owner.search.searchField as? PaneSearchField)?.activate?() }
        fixture.defaults.set(true, forKey: "showPreviewPane")
        owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
        try #require(owner.commandSelection == [entries[secondary ? 1 : 0]])
        try await body(PreviewEditContext(fixture: fixture, owner: owner, pane: pane, entries: entries,
            listings: listings, preparation: preparation, sheet: sheet, content: content, secondary: secondary))
    } catch {
        await cleanup()
        throw error
    }
    await cleanup()
}

extension AppKitWindowTests.PreviewTagEditTests {
    @Test(arguments: [false, true], ["pane", "selection", "pending", "clear", "collapse", "close", "detach", "hidden", "reparent", "window", "rebind", "home", "scoped"])
    func retainedEditControlsRefuseAdmissionBeforePreparation(_ secondary: Bool, _ invalidation: String) async throws {
        try await withPreviewEditContext(secondary: secondary) { c in
            let button = try c.button()
            try #require(button.isEnabled)
            let action = try #require(button.action)
            let originalWindow = try #require(c.owner.window)
            let shell = originalWindow.contentViewController
            var movedWindow: NSWindow?
            defer {
                if let movedWindow {
                    movedWindow.contentViewController = nil
                    movedWindow.contentView = nil
                    originalWindow.contentViewController = shell
                    movedWindow.delegate = nil
                    movedWindow.close()
                }
            }
            switch invalidation {
            case "pane": c.activateOtherPane()
            case "selection": c.browser.select(urls: [])
            case "pending":
                let destination = c.fixture.root.appendingPathComponent("Pending")
                if secondary { c.pane.navigate(destination) } else { c.owner.navigate(destination) }
                _ = await c.listing.next()
            case "clear": c.owner.filePreview.clearPreview()
            case "collapse":
                c.fixture.defaults.set(false, forKey: "showPreviewPane")
                c.owner.applyPresentationSettings(ExplorerSettingsValues(defaults: c.fixture.defaults), changedKey: "showPreviewPane")
            case "close": c.owner.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            case "detach": button.removeFromSuperview()
            case "hidden": c.owner.filePreview.view.isHidden = true
            case "reparent":
                button.removeFromSuperview()
                c.owner.window?.contentView?.addSubview(button)
            case "window":
                let host = NSWindow(contentRect: originalWindow.contentLayoutRect,
                    styleMask: [.borderless], backing: .buffered, defer: true)
                host.isReleasedWhenClosed = false
                movedWindow = host
                originalWindow.contentViewController = nil
                host.contentViewController = shell
            case "rebind": c.owner.filePreview.refreshTagActivation()
            case "scoped":
                let scope = try ScopedTagLocation(tag: "Scoped", roots: [c.fixture.root])
                if secondary { c.pane.navigate(.scopedTag(scope)) }
                else { c.owner.navigate(.scopedTag(scope)) }
            case "home":
                if secondary { c.pane.navigate(.home) } else { c.owner.showHome() }
            default: Issue.record("Unknown invalidation")
            }
            let counts = c.content.counts
            #expect(button.sendAction(action, to: button.target))
            #expect(!button.accessibilityPerformPress())
            await c.owner.drainTagPreparation()
            #expect(c.preparation.requests.withLock { $0.isEmpty })
            #expect(c.sheet.alert == nil && c.owner.window?.attachedSheet == nil)
            #expect(c.preparation.writes.withLock { $0 } == 0)
            #expect(c.fixture.application.operationTask == nil && c.fixture.application.undoStack.isEmpty)
            #expect(c.content.counts == counts)
        }
    }

    @Test(arguments: [false, true])
    func cancelledListingRenewsEditBindingWithoutPreviewReads(_ secondary: Bool) async throws {
        try await withPreviewEditContext(secondary: secondary) { c in
            let old = try c.button()
            let action = try #require(old.action)
            let counts = c.content.counts
            let labels = previewEditViews(c.owner.filePreview.view).compactMap { $0 as? NSTextField }.map(\.stringValue)
            let selections = [c.owner.browser.selected, c.pane.browser.selected]
            let histories = [c.owner.history, c.pane.history]
            if secondary { c.pane.refresh() } else { c.owner.refresh(nil) }
            let task = try #require(secondary ? c.pane.task : c.owner.listingTask)
            let request = await c.listing.next()
            let pending = try c.button()
            #expect(pending !== old && !pending.isEnabled)
            #expect(old.sendAction(action, to: old.target))
            #expect(c.preparation.requests.withLock { $0.isEmpty })
            task.cancel()
            request.finish(CancellationError())
            await task.value
            let recovered = try c.button()
            try #require(recovered !== pending && recovered !== old && recovered.isEnabled)
            #expect(old.superview == nil && pending.superview == nil)
            #expect(!old.accessibilityPerformPress() && !pending.accessibilityPerformPress())
            #expect(c.content.counts == counts)
            #expect(previewEditViews(c.owner.filePreview.view).compactMap { $0 as? NSTextField }.map(\.stringValue) == labels)
            #expect([c.owner.browser.selected, c.pane.browser.selected] == selections)
            #expect([c.owner.history, c.pane.history] == histories)
            try #require(recovered.accessibilityPerformPress())
            await c.owner.drainTagPreparation()
            let alert = try #require(c.sheet.alert)
            #expect((alert.accessoryView as? NSTokenField)?.objectValue as? [String] == ["Live tag"])
            await c.sheet.dismiss { alert.buttons[1].performClick(nil) }
            #expect(c.sheet.responses == [.alertSecondButtonReturn])
            #expect(c.content.counts == counts && c.preparation.writes.withLock { $0 } == 0)
        }
    }

    @Test(arguments: [false, true], ["activateOther", "selection", "pending"])
    func admittedPreparationRetainsOriginalPaneButRejectsStaleSelection(_ secondary: Bool, _ change: String) async throws {
        let barrier = PreviewEditBarrier()
        try await withPreviewEditContext(secondary: secondary, barrier: barrier) { c in
            let button = try c.button()
            try #require(button.accessibilityPerformPress())
            await barrier.wait()
            #expect(c.sheet.alert == nil)
            let originalFolder = try #require(c.browser.acceptedColumnFolder)
            if change == "activateOther" { c.activateOtherPane() }
            else if change == "selection" { c.browser.select(urls: []) }
            else {
                let destination = c.fixture.root.appendingPathComponent("Pending after admission")
                if secondary { c.pane.navigate(destination) } else { c.owner.navigate(destination) }
                _ = await c.listing.next()
            }
            let counts = c.content.counts
            await barrier.release()
            await c.owner.drainTagPreparation()
            #expect(c.preparation.requests.withLock { $0.map(\.urls) } == [[c.entry.url]])
            #expect(c.preparation.requests.withLock { $0.map(\.roots) } == [[originalFolder]])
            if change == "activateOther" {
                let alert = try #require(c.sheet.alert)
                let parent = try #require(c.owner.window)
                try #require(parent.attachedSheet === alert.window && alert.window.sheetParent === parent)
                #expect(alert.messageText == "Tags for \(c.entry.name)")
                #expect((alert.accessoryView as? NSTokenField)?.objectValue as? [String] == ["Live tag"])
                #expect(c.owner.secondaryIsActive == !secondary)
                #expect([c.owner.browser.selected, c.pane.browser.selected] == [[c.entries[0]], [c.entries[1]]])
                await c.sheet.dismiss { alert.buttons[1].performClick(nil) }
                #expect(c.sheet.responses == [.alertSecondButtonReturn])
            } else {
                #expect(c.sheet.alert == nil && c.owner.window?.attachedSheet == nil)
            }
            #expect(c.content.counts == counts)
            #expect(c.preparation.writes.withLock { $0 } == 0)
            #expect(c.fixture.application.operationTask == nil && c.fixture.application.undoStack.isEmpty)
        }
    }
}

@MainActor
private final class PreviewEditResponderWindow: NSWindow {
    var logicalResponder: NSResponder?
    var logicalSheet: NSWindow?
    var focusChanges = 0
    override var firstResponder: NSResponder? { logicalResponder }
    override var attachedSheet: NSWindow? { logicalSheet }
    override func makeFirstResponder(_ responder: NSResponder?) -> Bool {
        logicalResponder = responder
        focusChanges += 1
        return true
    }
}

extension AppKitWindowTests.PreviewTagEditTests {
    @Test func editRenewalPreservesOnlyOwnedFocusAndDateProjectionIsPassive() async throws {
        try await withDetailsWidthFixture { fixture in
            let pane = FilePreviewPane(dateTimeFormat: .universal)
            let content = PreviewEditContent()
            pane.availability = { _ in content.availability += 1; return .local }
            pane.makeContent = { content.make($0, in: $1) }
            var launches = 0
            var eligible = true
            pane.captureTagEdit = { _ in
                guard eligible else { return nil }
                return { launches += 1 }
            }
            let window = PreviewEditResponderWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 650),
                styleMask: [.borderless], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            window.contentViewController = pane
            defer {
                pane.closePresentation()
                pane.clearPreview()
                window.logicalSheet = nil
                window.logicalResponder = nil
                window.contentViewController = nil
                window.contentView = nil
                window.delegate = nil
                window.close()
            }
            let url = fixture.root.appendingPathComponent("Untagged.txt")
            let entry = FileEntry(url: url, id: url.path, name: url.lastPathComponent,
                isDirectory: false, isPackage: false, isSymbolicLink: false, isPlaceholder: false,
                size: 1, modified: .distantPast, created: .distantPast,
                kind: "Cached untagged file", typeIdentifier: "public.data", tags: [])
            @MainActor func button() throws -> NSButton {
                try #require(previewEditViews(pane.view).compactMap { $0 as? NSButton }.first { $0.title == "Edit Tags…" })
            }
            pane.updateSelection([entry])
            let first = try button()
            try #require(first.isEnabled && first.acceptsFirstResponder)
            #expect(first.accessibilityLabel()?.contains(entry.name) == true)
            #expect(first.toolTip?.contains(entry.name) == true)
            #expect(first.accessibilityPerformPress())
            #expect(launches == 1)
            let counts = content.counts
            let focus = window.focusChanges
            pane.setDateTimeFormat(.application)
            pane.synchronizeDateClock()
            if let generation = pane.dateClockGeneration { pane.dateClockTick(generation: generation) }
            pane.setDateTimeFormat(.universal)
            #expect(try button() === first)
            #expect(content.counts == counts && window.focusChanges == focus)

            window.logicalResponder = first
            pane.refreshTagActivation()
            let second = try button()
            #expect(second !== first && first.superview == nil)
            #expect(window.logicalResponder === second && window.focusChanges == focus + 1)
            #expect(content.counts == counts && !first.accessibilityPerformPress())
            window.logicalResponder = second
            pane.updateSelection([entry])
            let third = try button()
            #expect(third !== second && window.logicalResponder === third)

            let tokenField = NSTokenField()
            window.logicalResponder = tokenField
            let beforeOtherFocus = window.focusChanges
            pane.refreshTagActivation()
            let fourth = try button()
            #expect(window.logicalResponder === tokenField && window.focusChanges == beforeOtherFocus)
            // Model sheet ownership without synthesizing native focus or input events.
            let sheetWindow = NSWindow(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
            sheetWindow.isReleasedWhenClosed = false
            defer { sheetWindow.delegate = nil; sheetWindow.close() }
            window.logicalSheet = sheetWindow
            window.logicalResponder = fourth
            pane.refreshTagActivation()
            #expect(window.logicalResponder === fourth && window.focusChanges == beforeOtherFocus)
            window.logicalSheet = nil

            let beforePassive = content.counts
            eligible = false
            pane.refreshTagActivation()
            let disabled = try button()
            #expect(!disabled.isEnabled && !disabled.accessibilityPerformPress())
            #expect(content.counts == beforePassive && launches == 1)
            eligible = true
            pane.updateSelection([])
            #expect(!previewEditViews(pane.view).contains { ($0 as? NSButton)?.title == "Edit Tags…" })
            pane.updateSelection([entry, entry])
            #expect(!previewEditViews(pane.view).contains { ($0 as? NSButton)?.title == "Edit Tags…" })
            pane.updateSelection([entry])
            let last = try button()
            pane.clearPreview()
            #expect(last.superview == nil && !last.accessibilityPerformPress())
            pane.updateSelection([entry])
            let closing = try button()
            pane.closePresentation()
            pane.updateSelection([entry])
            #expect(closing.superview == nil && !closing.accessibilityPerformPress())
            #expect(!previewEditViews(pane.view).contains { ($0 as? NSButton)?.title == "Edit Tags…" })
            #expect(launches == 1)
        }
    }

    @Test(arguments: [false, true])
    func nestedSelectedItemKeepsAcceptedFolderRoot(_ secondary: Bool) async throws {
        try await withPreviewEditContext(secondary: secondary) { c in
            let root = try #require(c.browser.acceptedColumnFolder)
            let url = root.appendingPathComponent("Nested/Child.txt")
            let nested = FileEntry(url: url, id: url.path, name: url.lastPathComponent,
                isDirectory: false, isPackage: false, isSymbolicLink: false, isPlaceholder: false,
                size: 1, modified: .distantPast, created: .distantPast,
                kind: "Cached nested file", typeIdentifier: "public.data", tags: [])
            if secondary { c.pane.refresh() } else { c.owner.refresh(nil) }
            let request = await c.listing.next()
            await request.deliver([nested], finished: true)
            request.finish()
            await (secondary ? c.pane.task : c.owner.listingTask)?.value
            c.browser.select(urls: [nested.url])
            try #require(c.owner.commandSelection == [nested] && c.browser.acceptedColumnFolder == root)
            let edit = try c.button()
            try #require(edit.accessibilityPerformPress())
            await c.owner.drainTagPreparation()
            #expect(c.preparation.requests.withLock { $0.map(\.roots) } == [[root]])
            #expect(c.preparation.requests.withLock { $0.map(\.urls) } == [[url]])
            #expect(root != url.deletingLastPathComponent())
            let alert = try #require(c.sheet.alert)
            #expect(alert.messageText == "Tags for Child.txt")
            await c.sheet.dismiss { alert.buttons[1].performClick(nil) }
            #expect(c.preparation.writes.withLock { $0 } == 0)
            #expect(c.fixture.application.operationTask == nil && c.fixture.application.undoStack.isEmpty)
        }
    }
}

@MainActor
private func showPreviewEditFixture(_ owner: ExplorerWindow, fixture: DetailsWidthFixture) throws {
    // A sheet can first show an attached fixture; complete that appearance before the passivity baseline.
    fixture.defaults.set(true, forKey: "showPreviewPane")
    owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
    let window = try #require(owner.window)
    window.orderFront(nil)
    try #require(window.isVisible)
}
