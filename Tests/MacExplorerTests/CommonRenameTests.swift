import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private func commonRenameViews(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { commonRenameViews($0) }
}

@MainActor
private final class CommonRenameContent {
    private(set) var counts = [0, 0, 0, 0]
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
    func icon(_ path: String) -> NSImage? { counts[3] += 1; return nil }
}

@MainActor
private final class CommonRenameSheets {
    struct Presentation {
        let alert: NSAlert
        let parent: NSWindow
    }
    private(set) var presentations: [Presentation] = []
    private(set) var responses: [NSApplication.ModalResponse] = []

    func present(_ alert: NSAlert, parent: NSWindow,
                 completion: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        presentations.append(Presentation(alert: alert, parent: parent))
        alert.beginSheetModal(for: parent) { [self] response in
            MainActor.assumeIsolated {
                completion(response)
                responses.append(response)
            }
        }
    }

    func waitForResponses(_ count: Int) async -> Bool {
        for _ in 0..<200 {
            if responses.count >= count { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return responses.count >= count
    }

    func cancel(_ presentation: Presentation) async throws {
        let count = responses.count + 1
        presentation.alert.buttons[1].performClick(nil)
        let completed = await waitForResponses(count)
        try #require(completed, "Owned Cancel callback must complete within two seconds")
        try #require(responses.last == .alertSecondButtonReturn)
        try #require(presentation.parent.attachedSheet == nil && presentation.parent.sheets.isEmpty)
        try #require(presentation.alert.window.sheetParent == nil)
        presentation.alert.window.orderOut(nil)
    }

    func cleanup() async {
        for presentation in presentations where presentation.parent.sheets.contains(presentation.alert.window) {
            presentation.parent.endSheet(presentation.alert.window, returnCode: .alertSecondButtonReturn)
        }
        let completed = await waitForResponses(presentations.count)
        #expect(completed, "Drain every owned sheet callback before restoring fixture globals")
        for presentation in presentations { presentation.alert.window.orderOut(nil) }
    }
}

extension AppKitWindowTests {
@MainActor
struct CommonRenameTests {
    // Files pin 37506839: MIT RenameAction 22ce69b admits HasSelection and opens
    // BulkRenameDialog for count > 1; Toolbar 5b37c01/97af11b binds that command.
    // MPL-2.0 dialog 8a0ccce and MIT f6fb2d/48c245d establish Rename/Cancel only.
    // Native captured-source preview and collision rejection remain deliberate adaptations.
    @Test(arguments: [false, true], FileBrowser.ViewMode.allCases)
    func commonRenameAdmitsExistingBatchSheet(_ secondary: Bool, mode: FileBrowser.ViewMode) async throws {
        try #require(ProcessInfo.processInfo.environment["MAC_EXPLORER_APPKIT_TEST_HOST"] == "1")
        try await withDetailsWidthFixture { fixture in
            let sheets = CommonRenameSheets()
            let preview = CommonRenameContent()
            let galleryContent = CommonRenameContent()
            var owner: ExplorerWindow?
            var galleries: [FileGalleryPreview] = []

            @MainActor func drain() async {
                await sheets.cleanup()
                guard let owner else { return }
                owner.cancelTagPreparation()
                await owner.drainTagPreparation()
                var tasks = [owner.listingTask, owner.gitTask, owner.companion?.task,
                    owner.companion?.gitTask, owner.browser.detailsFitTask,
                    owner.browser.automaticDetailsFitTask, owner.companion?.browser.detailsFitTask,
                    owner.companion?.browser.automaticDetailsFitTask,
                    fixture.application.operationTask].compactMap { $0 }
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

            do {
                let folders = try [fixture.folder("Primary"), fixture.folder("Companion")]
                let entries = try folders.map { folder in
                    try ["Zulu.txt", "Alpha.txt"].map { name in
                        let url = folder.appendingPathComponent(name)
                        try Data([65]).write(to: url)
                        return FileEntry(url: url, id: url.path, name: name,
                            isDirectory: false, isPackage: false, isSymbolicLink: false, isPlaceholder: false,
                            size: 1, modified: .distantPast, created: .distantPast,
                            kind: "Cached text file", typeIdentifier: "public.plain-text", tags: [])
                    }
                }
                let read: DirectoryReadOperation = { _, _, receive in
                    await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
                }
                let controller = fixture.window(commitFactory: {
                    GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
                }, readDirectory: read, quickLookPanelAccess: QuickLookPanelAccess(
                    create: { Issue.record("Common Rename must not create Quick Look"); return nil },
                    existing: { nil }), gitReader: { _ in nil })
                owner = controller
                controller.filePreview.availability = { preview.available($0) }
                controller.filePreview.makeContent = { preview.make($0, in: $1) }
                controller.fileCommandSheet = { sheets.present($0, parent: $1, completion: $2) }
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
                    try #require(browser.entries.isEmpty && browser.selected.isEmpty)
                    browser.viewMode = .gallery
                    let gallery = try #require(commonRenameViews(browser.view)
                        .compactMap { $0 as? FileGalleryPreview }.first)
                    gallery.availability = { galleryContent.available($0) }
                    gallery.makeContent = { galleryContent.make($0, in: $1) }
                    gallery.iconForFile = { galleryContent.icon($0) }
                    galleries.append(gallery)
                    browser.viewMode = mode
                }
                let parent = try #require(controller.window)
                parent.setContentSize(NSSize(width: 1800, height: 900))
                parent.orderFront(nil)
                try #require(parent.isVisible)
                let previewItem = try #require(controller.splits.splitViewItems.first {
                    $0.viewController === controller.filePreview
                })
                try #require(previewItem.isCollapsed)
                controller.browser.display(entries[0], directory: folders[0])
                pane.browser.display(entries[1], directory: folders[1])
                controller.browser.select(urls: entries[0].prefix(secondary ? 1 : 2).map(\.url))
                pane.browser.select(urls: entries[1].prefix(secondary ? 2 : 1).map(\.url))
                let primary = try #require(controller.search.searchField as? PaneSearchField)
                try #require(primary.activate != nil && pane.activate != nil)
                if secondary { primary.activate?(); pane.activate?() }
                else { pane.activate?(); primary.activate?() }
                let browser = secondary ? pane.browser : controller.browser
                let folder = folders[secondary ? 1 : 0].standardizedFileURL
                let selection = controller.commandSelection
                try #require(controller.commandBrowser === browser && selection == browser.selected)
                try #require(selection.count == 2 && Set(selection.map(\.url)) == Set(entries[secondary ? 1 : 0].map(\.url)))
                try #require(controller.secondaryIsActive == secondary && controller.commandRoute == .folder(folder))
                try #require(controller.fileCommandsAllowed && browser.acceptedColumnFolder == folder)
                try #require(!browser.showingHome && !browser.isSuspended)
                try #require(!fixture.application.isOperating && fixture.application.operationTask == nil)
                try #require(fixture.application.ejecting.isEmpty && fixture.application.undoStack.isEmpty)
                try #require(parent.sheets.isEmpty && sheets.presentations.isEmpty)
                let selections = [controller.browser.selected, pane.browser.selected]
                let histories = [controller.history, pane.history]
                let options = [controller.options, pane.options]
                let accepted = [controller.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder]
                let layouts = [controller.browser.viewMode, pane.browser.viewMode]
                try #require(accepted == folders.map { $0.standardizedFileURL })
                try #require(controller.history.location == .folder(folders[0].standardizedFileURL)
                    && pane.route == .folder(folders[1].standardizedFileURL))
                try #require(selections[secondary ? 0 : 1].count == 1)
                try #require(!controller.browser.showingHome && !pane.browser.showingHome
                    && !controller.browser.isSuspended && !pane.browser.isSuspended)
                try #require(layouts == [mode, mode])
                let previewCounts = preview.counts
                let galleryCounts = galleryContent.counts
                let identity = controller.commandIdentity

                @MainActor func unchanged() throws {
                    try #require(controller.commandBrowser === browser && controller.commandSelection == selection)
                    try #require(controller.commandIdentity == identity && controller.secondaryIsActive == secondary)
                    try #require(controller.commandRoute == .folder(folder) && controller.commandLocation == folder)
                    try #require([controller.browser.selected, pane.browser.selected] == selections)
                    try #require([controller.history, pane.history] == histories && [controller.options, pane.options] == options)
                    try #require([controller.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder] == accepted)
                    try #require([controller.browser.viewMode, pane.browser.viewMode] == layouts)
                    try #require(previewItem.isCollapsed && preview.counts == previewCounts && galleryContent.counts == galleryCounts)
                    try #require(!fixture.application.isOperating && fixture.application.operationTask == nil)
                    try #require(fixture.application.ejecting.isEmpty && fixture.application.undoStack.isEmpty)
                }
                @MainActor func batchForm(_ presentation: CommonRenameSheets.Presentation) throws {
                    let alert = presentation.alert
                    try #require(presentation.parent === parent && parent.attachedSheet === alert.window)
                    try #require(alert.window.sheetParent === parent && alert.window.isSheet)
                    try #require(alert.messageText == "Rename 2 Items" && alert.buttons.map(\.title) == ["Rename", "Cancel"])
                    let accessory = try #require(alert.accessoryView)
                    let fields = commonRenameViews(accessory).compactMap { $0 as? NSTextField }.filter(\.isEditable)
                    try #require(fields.map { $0.accessibilityLabel() } == ["Find", "Replace with", "Prefix", "Suffix"])
                    try #require(fields.allSatisfy { $0.stringValue.isEmpty && $0.window === alert.window })
                    let find = try #require(fields.first)
                    // Establish the actual Find editor if AppKit has not installed it yet; no text or range injection.
                    if find.currentEditor() == nil { try #require(alert.window.makeFirstResponder(find)) }
                    let editor = try #require(find.currentEditor() as? NSTextView)
                    try #require(editor.isFieldEditor && editor.window === alert.window && alert.window.firstResponder === editor)
                    try #require(editor.string.isEmpty)
                    try #require(alert.window.fieldEditor(false, for: find) === editor && (editor.delegate as AnyObject?) === find)
                    try #require(alert.window.initialFirstResponder === find)
                    let output = try #require(commonRenameViews(accessory).compactMap { $0 as? NSTextView }
                        .first { $0.accessibilityLabel() == "Rename preview: original and new names" })
                    try #require(output.string == selection.map { "\($0.url.lastPathComponent) → \($0.url.lastPathComponent)" }.joined(separator: "\n"))
                    try #require(!alert.buttons[0].isEnabled)
                    try unchanged()
                }

                let explicit = NSMenuItem(title: "Rename Selected Items…", action: #selector(ExplorerWindow.batchRenameItems(_:)), keyEquivalent: "")
                try #require(controller.validateMenuItem(explicit))
                controller.batchRenameItems(nil)
                try #require(sheets.presentations.count == 1)
                let positive = try #require(sheets.presentations.first)
                try batchForm(positive)
                try await sheets.cancel(positive)
                try #require(sheets.responses == [.alertSecondButtonReturn])
                try unchanged()
                let admissionBaseline = sheets.presentations.count
                let responseBaseline = sheets.responses.count
                try #require(parent.sheets.isEmpty && parent.attachedSheet == nil)

                let chromeRoot = try #require(parent.contentView)
                let bar = try #require(commonRenameViews(chromeRoot).compactMap { $0 as? FilesCommandBar }.first)
                parent.contentView?.layoutSubtreeIfNeeded()
                controller.validateCommands()
                bar.layoutSubtreeIfNeeded()
                try #require(bar.bounds.width >= 1100)
                let rename = try #require(commonRenameViews(bar).compactMap { $0 as? NSButton }
                    .first { $0.identifier?.rawValue == "rename" })
                try #require(rename.target === controller && rename.action == #selector(ExplorerWindow.renameItem(_:)))
                let menu = NSMenuItem(title: "Rename…", action: #selector(ExplorerWindow.renameItem(_:)), keyEquivalent: "")
                // These expectations must all run before the missing admission is recorded.
                #expect(controller.validateMenuItem(menu))
                #expect(!rename.isHiddenOrHasHiddenAncestor)
                #expect(rename.isEnabled)
                controller.renameItem(nil)
                #expect(sheets.presentations.count == admissionBaseline + 1)
                if sheets.presentations.count > admissionBaseline {
                    let common = sheets.presentations[admissionBaseline]
                    try #require(common.alert !== positive.alert)
                    try batchForm(common)
                    try await sheets.cancel(common)
                    try #require(sheets.responses.count == responseBaseline + 1)
                }
                try unchanged()
            } catch {
                await drain()
                throw error
            }
            await drain()
        }
    }
}
}
