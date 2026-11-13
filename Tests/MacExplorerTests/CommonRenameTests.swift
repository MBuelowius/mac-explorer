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

@MainActor
private final class CommonRenameOperation {
    var task: Task<Void, Never>?
}

@MainActor
private final class CommonRenameOwner {
    let fixture: DetailsWidthFixture
    let controller: ExplorerWindow
    let pane: CompanionPane
    let secondary: Bool
    let folders: [URL]
    let entries: [[FileEntry]]
    let sheets = CommonRenameSheets()
    let preview = CommonRenameContent()
    let galleryContent = CommonRenameContent()
    let completedOperation = CommonRenameOperation()
    var galleries: [FileGalleryPreview] = []
    var retiredPanes: [CompanionPane] = []
    var retainedTasks: [Task<Void, Never>] = []
    var retainedQueries: [Task<TagMetadataQuery.Result, any Error>] = []
    var retainedQueryOwners: [TagMetadataQuery] = []
    var browser: FileBrowser { secondary ? pane.browser : controller.browser }
    var folder: URL { folders[secondary ? 1 : 0] }
    var originals: [FileEntry] { Array(entries[secondary ? 1 : 0].prefix(2)) }
    let read: DirectoryReadOperation

    init(_ fixture: DetailsWidthFixture, secondary: Bool) throws {
        self.fixture = fixture
        self.secondary = secondary
        let folders = try [fixture.folder("Primary"), fixture.folder("Companion")]
        self.folders = folders
        entries = try folders.map { folder in
            try ["Alpha.txt", "Zulu.txt", "Later.txt"].map { name in
                let url = folder.appendingPathComponent(name)
                try Data(name.utf8).write(to: url)
                return FileEntry(url: url, id: url.path, name: name, isDirectory: false,
                    isPackage: false, isSymbolicLink: false, isPlaceholder: false, size: 1,
                    modified: .distantPast, created: .distantPast, kind: "Cached text file",
                    typeIdentifier: "public.plain-text", tags: [])
            }
        }
        let read: DirectoryReadOperation = { _, _, receive in
            await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
        }
        self.read = read
        let controller = fixture.window(commitFactory: {
            GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
        }, readDirectory: read, quickLookPanelAccess: QuickLookPanelAccess(
            create: { Issue.record("Common Rename must not create Quick Look"); return nil },
            existing: { nil }), gitReader: { _ in nil })
        self.controller = controller
        controller.openCompanion(.folder(folders[1]), readDirectory: read)
        pane = try #require(controller.companion)
        let sheets = self.sheets
        let preview = self.preview
        let completedOperation = self.completedOperation
        let app = fixture.application
        controller.fileCommandSheet = { [weak app] alert, parent, completion in
            sheets.present(alert, parent: parent) { response in
                completion(response)
                completedOperation.task = app?.operationTask
            }
        }
        controller.filePreview.availability = { preview.available($0) }
        controller.filePreview.makeContent = { preview.make($0, in: $1) }
    }

    func prepare() async throws {
        controller.browser.setAutomaticallyFitsDetailsColumns(false)
        pane.browser.setAutomaticallyFitsDetailsColumns(false)
        pane.address.readFolders = { _, _ in [] }
        controller.navigate(folders[0])
        await controller.listingTask?.value
        await controller.gitTask?.value
        await pane.task?.value
        await pane.gitTask?.value
        let content = galleryContent
        for browser in [controller.browser, pane.browser] {
            try #require(browser.entries.isEmpty && browser.selected.isEmpty)
            browser.viewMode = .gallery
            let gallery = try #require(commonRenameViews(browser.view).compactMap { $0 as? FileGalleryPreview }.first)
            gallery.availability = { content.available($0) }
            gallery.makeContent = { content.make($0, in: $1) }
            gallery.iconForFile = { content.icon($0) }
            galleries.append(gallery)
            browser.viewMode = .details
        }
        let parent = try #require(controller.window)
        parent.setContentSize(NSSize(width: 1800, height: 900))
        parent.orderFront(nil)
        try #require(parent.isVisible)
        try #require(controller.splits.splitViewItems.first { $0.viewController === controller.filePreview }?.isCollapsed == true)
        controller.browser.display(entries[0], directory: folders[0])
        pane.browser.display(entries[1], directory: folders[1])
        controller.browser.select(urls: entries[0].prefix(secondary ? 1 : 2).map(\.url))
        pane.browser.select(urls: entries[1].prefix(secondary ? 2 : 1).map(\.url))
        try activate(secondary)
        try #require(controller.commandSelection == originals)
        try #require(controller.browser.acceptedColumnFolder == folders[0].standardizedFileURL
            && pane.browser.acceptedColumnFolder == folders[1].standardizedFileURL)
        try #require(fixture.application.undoStack.isEmpty && !fixture.application.isOperating
            && fixture.application.ejecting.isEmpty)
    }

    func activate(_ companion: Bool) throws {
        let callback = try #require(companion ? pane.activate : (controller.search.searchField as? PaneSearchField)?.activate)
        callback()
    }

    func sheet() throws -> CommonRenameSheets.Presentation {
        let presentation = try #require(sheets.presentations.last)
        let parent = try #require(controller.window)
        try #require(presentation.parent === parent && parent.attachedSheet === presentation.alert.window)
        try #require(presentation.alert.window.sheetParent === parent)
        try #require(presentation.alert.messageText == "Rename 2 Items")
        try #require(presentation.alert.buttons.map(\.title) == ["Rename", "Cancel"])
        return presentation
    }

    func edit(_ label: String, to value: String, in alert: NSAlert) throws {
        let accessory = try #require(alert.accessoryView)
        let field = try #require(commonRenameViews(accessory).compactMap { $0 as? NSTextField }
            .first { $0.isEditable && $0.accessibilityLabel() == label })
        // Commit scenarios drive the existing field delegate; no backend or preview-value injection.
        field.stringValue = value
        let delegate = try #require(field.delegate)
        delegate.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: field))
    }

    func finishRename(_ presentation: CommonRenameSheets.Presentation) async throws {
        let count = sheets.responses.count + 1
        presentation.alert.buttons[0].performClick(nil)
        let completed = await sheets.waitForResponses(count)
        try #require(completed && sheets.responses.last == .alertFirstButtonReturn)
        presentation.alert.window.orderOut(nil)
    }

    func retainWork() {
        retainedTasks += [controller.listingTask, controller.gitTask,
            controller.browser.detailsFitTask, controller.browser.automaticDetailsFitTask,
            fixture.application.operationTask].compactMap { $0 }
        retainedTasks += Array(controller.address.folderTasks.values)
        let panes = [pane] + retiredPanes + (controller.companion.map { [$0] } ?? [])
        for pane in panes {
            retainedTasks += [pane.task, pane.gitTask, pane.browser.detailsFitTask,
                pane.browser.automaticDetailsFitTask].compactMap { $0 }
            retainedTasks += Array(pane.address.folderTasks.values)
        }
        for search in [controller.scopedTagSearch] + panes.map(\.scopedTagSearch) {
            if let task = search.queryTask { retainedQueries.append(task) }
            if let task = search.deliveryTask { retainedTasks.append(task) }
            if let query = search.queryOwner {
                retainedQueryOwners.append(query)
                if let task = query.pendingMetadataWork { retainedTasks.append(task) }
            }
        }
    }

    func cleanup() async {
        await sheets.cleanup()
        controller.fileCommandSheet = { _, _, _ in Issue.record("Sheet requested after owner teardown") }
        controller.cancelTagPreparation()
        var tasks = retainedTasks + [controller.listingTask, controller.gitTask,
            controller.browser.detailsFitTask, controller.browser.automaticDetailsFitTask,
            fixture.application.operationTask].compactMap { $0 }
        tasks += Array(controller.address.folderTasks.values)
        let panes = [pane] + retiredPanes + (controller.companion.map { [$0] } ?? [])
        var queries = retainedQueries
        var queryOwners = retainedQueryOwners
        for search in [controller.scopedTagSearch] + panes.map(\.scopedTagSearch) {
            fixture.track(search)
            if let task = search.queryTask { queries.append(task) }
            if let task = search.deliveryTask { tasks.append(task) }
            if let query = search.queryOwner {
                queryOwners.append(query)
                if let task = query.pendingMetadataWork { tasks.append(task) }
            }
            search.stop()
        }
        controller.address.cancelPendingWork()
        controller.sidebar.cancelPendingNavigation()
        for pane in panes {
            tasks += [pane.task, pane.gitTask, pane.browser.detailsFitTask,
                pane.browser.automaticDetailsFitTask].compactMap { $0 }
            tasks += Array(pane.address.folderTasks.values)
            pane.stop()
            pane.browser.suspendFolderSurface()
        }
        controller.browser.suspendFolderSurface()
        for query in queryOwners { query.cancel() }
        for query in queries { query.cancel() }
        for task in tasks { task.cancel() }
        controller.filePreview.closePresentation()
        controller.filePreview.clearPreview()
        for gallery in galleries { gallery.clearPreview() }
        for task in tasks { await task.value }
        for query in queries { _ = await query.result }
        await controller.drainTagPreparation()
        for pane in panes {
            await pane.drainGitStatus()
            await pane.browser.gitCommitDetails.shutdown()
        }
        await controller.browser.gitCommitDetails.shutdown()
        controller.filePreview.availability = { _ in .local }
        controller.filePreview.makeContent = { _, _ in nil }
        for gallery in galleries {
            gallery.availability = { _ in .local }
            gallery.makeContent = { _, _ in nil }
            gallery.iconForFile = { _ in nil }
        }
        retainedTasks = []
        retainedQueries = []
        retainedQueryOwners = []
        completedOperation.task = nil
        retiredPanes = []
        galleries = []
    }
}

@MainActor
private func withCommonRenameOwner(_ secondary: Bool,
    body: @MainActor (CommonRenameOwner) async throws -> Void) async throws {
    try #require(ProcessInfo.processInfo.environment["MAC_EXPLORER_APPKIT_TEST_HOST"] == "1")
    try await withDetailsWidthFixture { fixture in
        let context = try CommonRenameOwner(fixture, secondary: secondary)
        do {
            try await context.prepare()
            try await body(context)
        } catch {
            await context.cleanup()
            throw error
        }
        await context.cleanup()
    }
}

extension AppKitWindowTests.CommonRenameTests {
    @Test(arguments: [false, true])
    func installedControlsAndPaneCallbacksAdmitBatch(_ secondary: Bool) async throws {
        try await withCommonRenameOwner(secondary) { c in
            let controller = c.controller
            let parent = try #require(controller.window)
            let root = try #require(parent.contentView)
            let bar = try #require(commonRenameViews(root).compactMap { $0 as? FilesCommandBar }.first)
            for route in ["button", "overflow", "table", "collection", "columns"] {
                c.browser.viewMode = route == "collection" ? .icons : route == "columns" ? .columns : .details
                try c.activate(secondary)
                let selection = controller.commandSelection
                let histories = [controller.history, c.pane.history]
                let options = [controller.options, c.pane.options]
                let selections = [controller.browser.selected, c.pane.browser.selected]
                let content = [c.preview.counts, c.galleryContent.counts]
                let before = c.sheets.presentations.count
                if route == "button" || route == "overflow" {
                    try c.activate(secondary)
                    if route == "overflow" {
                        let presentation = try #require(bar.makeCustomizationMenu().items
                            .first { $0.title == "Presentation" }?.submenu)
                        for command in presentation.items {
                            let menu = try #require(command.submenu)
                            menu.update()
                            let label = try #require(menu.items.firstIndex { $0.title == "Show Label" })
                            if menu.items[label].state == .off { menu.performActionForItem(at: label) }
                        }
                    }
                    parent.setContentSize(NSSize(width: route == "overflow" ? 1100 : 1800, height: 900))
                    controller.validateCommands()
                    parent.contentView?.layoutSubtreeIfNeeded()
                    bar.needsLayout = true
                    bar.layoutSubtreeIfNeeded()
                    if route == "button" {
                        let button = try #require(commonRenameViews(bar).compactMap { $0 as? NSButton }
                            .first { $0.identifier?.rawValue == "rename" })
                        try #require(!button.isHiddenOrHasHiddenAncestor && button.isEnabled)
                        button.performClick(nil)
                    } else {
                        bar.menuNeedsUpdate(bar.overflowMenu)
                        bar.overflowMenu.update()
                        let index = try #require(bar.overflowMenu.items.firstIndex { $0.representedObject as? String == "rename" })
                        try #require(bar.overflowMenu.items[index].isEnabled)
                        try #require(bar.overflowMenu.items[index].target === controller)
                        bar.overflowMenu.performActionForItem(at: index)
                    }
                } else {
                    try c.activate(!secondary)
                    let callback = try #require(route == "collection" ? c.browser.collection.rename : c.browser.table.rename)
                    callback()
                }
                try #require(c.sheets.presentations.count == before + 1)
                let sheet = try c.sheet()
                try #require(controller.commandBrowser === c.browser && controller.secondaryIsActive == secondary)
                try #require(controller.commandSelection == selection)
                try await c.sheets.cancel(sheet)
                #expect([controller.history, c.pane.history] == histories && [controller.options, c.pane.options] == options)
                #expect([controller.browser.selected, c.pane.browser.selected] == selections)
                #expect([c.preview.counts, c.galleryContent.counts] == content)
                #expect(c.fixture.application.undoStack.isEmpty && !c.fixture.application.isOperating)
            }
        }
    }

    @Test(arguments: [false, true])
    func blockedOwnersAndRetainedInstalledCallbacksStayPassive(_ secondary: Bool) async throws {
        try await withCommonRenameOwner(secondary) { c in
            let owner = c.controller
            let app = c.fixture.application
            let before = c.sheets.presentations.count
            c.browser.select(urls: [])
            owner.renameItem(nil)
            #expect(c.sheets.presentations.count == before)
            c.browser.select(urls: c.originals.map(\.url))
            try #require(owner.commandSelection.count == 2)
            // The task is admitted synchronously; cancellation releases its bounded fake work.
            app.runOperation(refreshAll: false) { try await Task.sleep(for: .seconds(5)) }
            let operation = try #require(app.operationTask)
            try #require(app.isOperating)
            owner.renameItem(nil)
            #expect(c.sheets.presentations.count == before)
            operation.cancel()
            await operation.value
            try #require(!app.isOperating)
            let scope = try ScopedTagLocation(tag: "Owned", roots: [c.folder])
            c.retainWork()
            if secondary { c.pane.navigate(.scopedTag(scope)) } else { owner.navigate(.scopedTag(scope)) }
            try #require(owner.commandRoute == .scopedTag(scope) && !owner.fileCommandsAllowed)
            owner.renameItem(nil)
            #expect(c.sheets.presentations.count == before)
            c.retainWork()
            if secondary { c.pane.navigate(.home) } else { owner.showHome() }
            try #require(owner.commandRoute == .home && owner.commandSelection.isEmpty)
            owner.renameItem(nil)
            #expect(c.sheets.presentations.count == before)
            if secondary { c.pane.navigate(c.folder) } else { owner.navigate(c.folder) }
            await (secondary ? c.pane.task : owner.listingTask)?.value
            await (secondary ? c.pane.gitTask : owner.gitTask)?.value
            c.browser.display(c.entries[secondary ? 1 : 0], directory: c.folder)
            c.browser.select(urls: c.originals.map(\.url))
            try c.activate(secondary)
            try #require(owner.commandSelection.count == 2)
            let table = try #require(c.pane.browser.table.rename)
            let collection = try #require(c.pane.browser.collection.rename)
            c.retainWork()
            c.pane.stop()
            table(); collection()
            #expect(c.sheets.presentations.count == before)
            c.retiredPanes.append(c.pane)
            owner.openCompanion(.folder(c.folders[1]), readDirectory: c.read)
            let replacement = try #require(owner.companion)
            replacement.address.readFolders = { _, _ in [] }
            replacement.browser.setAutomaticallyFitsDetailsColumns(false)
            await replacement.task?.value
            await replacement.gitTask?.value
            try #require(replacement !== c.pane && c.pane.isClosed)
            table(); collection()
            #expect(c.sheets.presentations.count == before)
            let retainedPrimary = try #require(owner.browser.table.rename)
            // Invoke the real close lifecycle; this is not proof of an OS close event.
            try #require(!app.isOperating && app.ejecting.isEmpty)
            try #require(app.applicationShouldTerminate(NSApp) == .terminateNow)
            c.retainWork()
            owner.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: owner.window))
            try #require(owner.isClosed)
            owner.renameItem(nil)
            retainedPrimary()
            #expect(c.sheets.presentations.count == before)
            #expect(app.undoStack.isEmpty && !app.isOperating)
        }
    }

    @Test(arguments: [false, true])
    func commitUsesCapturedSourcesAfterSameOwnerSelectionChanges(_ secondary: Bool) async throws {
        try await withCommonRenameOwner(secondary) { c in
            let owner = c.controller
            let selection = owner.commandSelection
            let identity = owner.commandIdentity
            let histories = [owner.history, c.pane.history]
            owner.renameItem(nil)
            let sheet = try c.sheet()
            try #require(owner.commandSelection == selection && owner.commandIdentity == identity)
            try c.edit("Prefix", to: "Renamed-", in: sheet.alert)
            try #require(sheet.alert.buttons[0].isEnabled)
            let accessory = try #require(sheet.alert.accessoryView)
            let output = try #require(commonRenameViews(accessory).compactMap { $0 as? NSTextView }
                .first { $0.accessibilityLabel() == "Rename preview: original and new names" })
            let capturedPreview = selection.map { "\($0.name) → Renamed-\($0.name)" }.joined(separator: "\n")
            try #require(output.string == capturedPreview)
            let later = c.entries[secondary ? 1 : 0][2]
            c.browser.select(urls: [later.url])
            try #require(owner.commandSelection == [later] && owner.commandIdentity == identity)
            #expect(output.string == capturedPreview)
            c.retainWork()
            try await c.finishRename(sheet)
            let operation = try #require(c.completedOperation.task)
            await operation.value
            #expect([owner.history, c.pane.history] == histories)
            #expect(owner.commandBrowser === c.browser && owner.secondaryIsActive == secondary)
            for entry in selection {
                let destination = entry.url.deletingLastPathComponent().appendingPathComponent("Renamed-" + entry.name)
                #expect(!FileManager.default.fileExists(atPath: entry.url.path))
                #expect(try Data(contentsOf: destination) == Data(entry.name.utf8))
            }
            #expect(try Data(contentsOf: later.url) == Data(later.name.utf8))
            #expect(!FileManager.default.fileExists(atPath: c.folder.appendingPathComponent("Renamed-" + later.name).path))
            let undo = try #require(c.fixture.application.undoStack.last)
            #expect(c.fixture.application.undoStack.count == 1 && undo.count == 2)
            #expect(Set(undo.compactMap(\.recordedMoveDestination)) == Set(selection.map(\.url)))
            #expect(Set(undo.map(\.recordedLocation)) == Set(selection.map {
                $0.url.deletingLastPathComponent().appendingPathComponent("Renamed-" + $0.name)
            }))
        }
    }

    @Test(arguments: [false, true])
    func collisionCancelAndStaleIdentityRefuseWrites(_ secondary: Bool) async throws {
        try await withCommonRenameOwner(secondary) { c in
            let owner = c.controller
            let selection = owner.commandSelection
            let histories = [owner.history, c.pane.history]
            let options = [owner.options, c.pane.options]
            let occupied = c.folder.appendingPathComponent("Taken-" + selection[0].name)
            try Data("Occupied".utf8).write(to: occupied)
            owner.renameItem(nil)
            let collision = try c.sheet()
            try c.edit("Prefix", to: "Taken-", in: collision.alert)
            #expect(!collision.alert.buttons[0].isEnabled)
            let accessory = try #require(collision.alert.accessoryView)
            let labels = commonRenameViews(accessory).compactMap { $0 as? NSTextField }.map(\.stringValue)
            #expect(labels.contains { $0.contains("conflicts with another item") })
            try await c.sheets.cancel(collision)
            #expect(owner.commandSelection == selection && [owner.history, c.pane.history] == histories)
            #expect([owner.options, c.pane.options] == options)
            #expect(c.fixture.application.undoStack.isEmpty && !c.fixture.application.isOperating)
            owner.renameItem(nil)
            let cancelled = try c.sheet()
            try c.edit("Prefix", to: "Cancelled-", in: cancelled.alert)
            try #require(cancelled.alert.buttons[0].isEnabled)
            try await c.sheets.cancel(cancelled)
            #expect(owner.commandSelection == selection && [owner.history, c.pane.history] == histories)
            owner.renameItem(nil)
            let stale = try c.sheet()
            let identity = owner.commandIdentity
            try c.edit("Prefix", to: "Stale-", in: stale.alert)
            try #require(stale.alert.buttons[0].isEnabled)
            let destination = try c.fixture.folder("New identity")
            c.retainWork()
            if secondary { c.pane.navigate(destination) } else { owner.navigate(destination) }
            await (secondary ? c.pane.task : owner.listingTask)?.value
            await (secondary ? c.pane.gitTask : owner.gitTask)?.value
            try #require(owner.commandIdentity != identity)
            try await c.finishRename(stale)
            #expect(c.fixture.application.operationTask == nil && c.fixture.application.undoStack.isEmpty)
            for entry in selection {
                #expect(try Data(contentsOf: entry.url) == Data(entry.name.utf8))
                for prefix in ["Taken-", "Cancelled-", "Stale-"] where prefix != "Taken-" || entry != selection[0] {
                    #expect(!FileManager.default.fileExists(atPath: c.folder.appendingPathComponent(prefix + entry.name).path))
                }
            }
            #expect(try Data(contentsOf: occupied) == Data("Occupied".utf8))
        }
    }
}
