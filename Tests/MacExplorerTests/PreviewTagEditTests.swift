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
