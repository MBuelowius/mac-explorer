import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private final class RenameSelectionSheet {
    private(set) var alert: NSAlert?
    private(set) var parent: NSWindow?
    private(set) var responses: [NSApplication.ModalResponse] = []
    private var waiter: CheckedContinuation<Void, Never>?

    func present(_ alert: NSAlert, parent: NSWindow,
                 completion: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        self.alert = alert
        self.parent = parent
        alert.beginSheetModal(for: parent) { [weak self] response in
            MainActor.assumeIsolated {
                completion(response)
                self?.responses.append(response)
                let waiter = self?.waiter
                self?.waiter = nil
                waiter?.resume()
            }
        }
        // Establish editing before promptName applies its own selection, without supplying a range.
        if let field = alert.accessoryView as? NSTextField, field.currentEditor() == nil {
            _ = alert.window.makeFirstResponder(field)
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
private final class RenameSelectionPreview {
    private(set) var counts = [0, 0, 0]

    func available(_ url: URL) -> QuickLookPreviewContent.Availability {
        counts[0] += 1
        return .local
    }

    func make(_ url: URL, in container: NSView) -> QuickLookPreviewContent {
        counts[1] += 1
        let view = NSView()
        container.addSubview(view)
        return QuickLookPreviewContent(view: view) { self.counts[2] += 1 }
    }
}

@MainActor
private func renameSelectionViews(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { renameSelectionViews($0) }
}

extension AppKitWindowTests {
@MainActor
struct RenameSelectionTests {
    // Files MIT BaseGroupableLayoutPage.cs 66cf3f054e2a037aeeaecad6e8dff73f0a137290:280-330
    // selects the ordinary raw name minus FileExtension's UTF-16 length. Native renameItem
    // currently selects the full name through promptName; only the range below is intended red.
    @Test(arguments: [false, true], FileBrowser.ViewMode.allCases)
    func renameSelectsOrdinaryFilenameStemInActualOwnedSheet(
        _ secondary: Bool, mode: FileBrowser.ViewMode
    ) async throws {
        // The synchronous host runs NSApplication.run; a missing host is a failure, never a skip.
        try #require(ProcessInfo.processInfo.environment["MAC_EXPLORER_APPKIT_TEST_HOST"] == "1")
        let fixture = try DetailsWidthFixture()
        let sheet = RenameSelectionSheet()
        let preview = RenameSelectionPreview()
        let galleryPreview = RenameSelectionPreview()
        var owner: ExplorerWindow?
        var galleries: [FileGalleryPreview] = []

        @MainActor func cleanup() async {
            // Complete the owned sheet callback while its parent and fixture globals still exist.
            await sheet.cleanup()
            if let owner {
                owner.cancelTagPreparation()
                await owner.drainTagPreparation()
                var tasks = [owner.listingTask, owner.gitTask, owner.companion?.task,
                    owner.companion?.gitTask, owner.browser.detailsFitTask,
                    owner.browser.automaticDetailsFitTask, owner.companion?.browser.detailsFitTask,
                    owner.companion?.browser.automaticDetailsFitTask].compactMap { $0 }
                tasks += Array(owner.address.folderTasks.values)
                if let pane = owner.companion { tasks += Array(pane.address.folderTasks.values) }
                var queries: [Task<TagMetadataQuery.Result, any Error>] = []
                var queryOwners: [TagMetadataQuery] = []
                for search in [owner.scopedTagSearch] + (owner.companion.map { [$0.scopedTagSearch] } ?? []) {
                    fixture.track(search)
                    if let task = search.queryTask { queries.append(task) }
                    if let task = search.deliveryTask { tasks.append(task) }
                    if let query = search.queryOwner {
                        queryOwners.append(query)
                        if let task = query.pendingMetadataWork { tasks.append(task) }
                    }
                    search.stop()
                }
                owner.address.cancelPendingWork()
                owner.sidebar.cancelPendingNavigation()
                owner.companion?.stop()
                owner.browser.suspendFolderSurface()
                owner.companion?.browser.suspendFolderSurface()
                for query in queryOwners { query.cancel() }
                for query in queries { query.cancel() }
                for task in tasks { task.cancel() }
                owner.filePreview.closePresentation()
                owner.filePreview.clearPreview()
                for gallery in galleries { gallery.clearPreview() }
                for query in queries { _ = await query.result }
                for task in tasks { await task.value }
                await owner.companion?.drainGitStatus()
                await owner.browser.gitCommitDetails.shutdown()
                await owner.companion?.browser.gitCommitDetails.shutdown()
            }
            await fixture.cleanup()
        }

        do {
            fixture.defaults.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
            let folders = ["Primary", "Companion"].map {
                fixture.root.appendingPathComponent($0, isDirectory: true)
            }
            let entries = folders.map { folder in
                let url = folder.appendingPathComponent("Report.txt")
                return FileEntry(url: url, id: url.path, name: "Report.txt",
                    isDirectory: false, isPackage: false, isSymbolicLink: false, isPlaceholder: false,
                    size: 128, modified: .distantPast, created: .distantPast,
                    kind: "Cached text file", typeIdentifier: "public.plain-text", tags: [])
            }
            let read: DirectoryReadOperation = { _, _, receive in
                await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
            }
            let controller = fixture.window(commitFactory: {
                GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
            }, readDirectory: read, quickLookPanelAccess: QuickLookPanelAccess(
                create: { Issue.record("Rename must not create a Quick Look panel"); return nil },
                existing: { nil }), gitReader: { _ in nil })
            owner = controller
            controller.filePreview.availability = { preview.available($0) }
            controller.filePreview.makeContent = { preview.make($0, in: $1) }
            controller.fileCommandSheet = { sheet.present($0, parent: $1, completion: $2) }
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
            for browser in [controller.browser, pane.browser] {
                // Install fake gallery content while empty, before any cached selection or appearance.
                browser.viewMode = .gallery
                let gallery = try #require(renameSelectionViews(browser.view)
                    .compactMap { $0 as? FileGalleryPreview }.first)
                gallery.availability = { galleryPreview.available($0) }
                gallery.makeContent = { galleryPreview.make($0, in: $1) }
                gallery.iconForFile = { _ in nil }
                galleries.append(gallery)
                browser.viewMode = mode
            }
            fixture.defaults.set(false, forKey: "showPreviewPane")
            controller.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
            let parent = try #require(controller.window)
            parent.orderFront(nil)
            try #require(parent.isVisible)
            let previewItem = try #require(controller.splits.splitViewItems.first {
                $0.viewController === controller.filePreview
            })
            try #require(previewItem.isCollapsed)
            controller.browser.display([entries[0]], directory: folders[0])
            pane.browser.display([entries[1]], directory: folders[1])
            controller.browser.select(urls: [entries[0].url])
            pane.browser.select(urls: [entries[1].url])
            let primary = try #require(controller.search.searchField as? PaneSearchField)
            try #require(primary.activate != nil && pane.activate != nil)
            if secondary { primary.activate?(); pane.activate?() }
            else { pane.activate?(); primary.activate?() }
            let browser = secondary ? pane.browser : controller.browser
            let entry = entries[secondary ? 1 : 0]
            let folder = folders[secondary ? 1 : 0].standardizedFileURL
            browser.select(urls: [entry.url])
            try #require(controller.commandBrowser === browser && controller.commandSelection == [entry])
            try #require(controller.secondaryIsActive == secondary && controller.commandRoute == .folder(folder))
            try #require(browser.acceptedColumnFolder == folder && !browser.showingHome && !browser.isSuspended)
            try #require(controller.browser.selected == [entries[0]] && pane.browser.selected == [entries[1]])
            try #require(controller.browser.viewMode == mode && pane.browser.viewMode == mode)
            try #require(!fixture.application.isOperating && fixture.application.operationTask == nil)
            try #require(fixture.application.undoStack.isEmpty)
            let histories = [controller.history, pane.history]
            let options = [controller.options, pane.options]
            let accepted = [controller.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder]
            let previewCounts = preview.counts
            let galleryCounts = galleryPreview.counts

            controller.renameItem(nil)

            let alert = try #require(sheet.alert)
            try #require(sheet.parent === parent && parent.attachedSheet === alert.window)
            try #require(alert.window.sheetParent === parent && alert.window.isSheet)
            let field = try #require(alert.accessoryView as? NSTextField)
            try #require(alert.messageText == "Rename Report.txt")
            try #require(field.stringValue == "Report.txt" && field.accessibilityLabel() == "Name")
            try #require(alert.buttons.map(\.title) == ["Save", "Cancel"])
            try #require(alert.window.initialFirstResponder === field && field.window === alert.window)
            let editor = try #require(field.currentEditor() as? NSTextView)
            try #require(editor.isFieldEditor && editor.window === alert.window)
            try #require(alert.window.firstResponder === editor)
            try #require(alert.window.fieldEditor(false, for: field) === editor)
            try #require((editor.delegate as AnyObject?) === field)
            try #require(editor.string == "Report.txt")
            try #require(controller.commandBrowser === browser && controller.commandSelection == [entry])
            try #require(controller.secondaryIsActive == secondary && controller.commandRoute == .folder(folder))
            try #require(browser.acceptedColumnFolder == folder && !browser.showingHome && !browser.isSuspended)
            try #require(!fixture.application.isOperating && fixture.application.operationTask == nil)
            try #require(fixture.application.undoStack.isEmpty)
            try #require([controller.history, pane.history] == histories && [controller.options, pane.options] == options)
            try #require([controller.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder] == accepted)
            try #require(controller.browser.selected == [entries[0]] && pane.browser.selected == [entries[1]])
            try #require(controller.browser.viewMode == mode && pane.browser.viewMode == mode)
            try #require(previewItem.isCollapsed && preview.counts == previewCounts && galleryPreview.counts == galleryCounts)
            // Intended baseline failure: AppKit currently selects all ten UTF-16 units.
            #expect(editor.selectedRange() == NSRange(location: 0, length: 6))

            await sheet.dismiss { alert.buttons[1].performClick(nil) }
            #expect(sheet.responses == [.alertSecondButtonReturn])
            #expect(parent.attachedSheet == nil && parent.sheets.isEmpty && alert.window.sheetParent == nil)
            #expect(!fixture.application.isOperating && fixture.application.operationTask == nil)
            #expect(fixture.application.undoStack.isEmpty)
            #expect([controller.history, pane.history] == histories && [controller.options, pane.options] == options)
            #expect([controller.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder] == accepted)
            #expect(controller.browser.selected == [entries[0]] && pane.browser.selected == [entries[1]])
            #expect(controller.commandBrowser === browser && controller.commandSelection == [entry])
            #expect(controller.secondaryIsActive == secondary)
            #expect(controller.browser.viewMode == mode && pane.browser.viewMode == mode)
            #expect(previewItem.isCollapsed && preview.counts == previewCounts && galleryPreview.counts == galleryCounts)
        } catch {
            await cleanup()
            throw error
        }
        await cleanup()
    }
}
}
