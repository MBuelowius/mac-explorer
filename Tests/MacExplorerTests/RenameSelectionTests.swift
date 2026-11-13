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
    var establishEditing = true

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
        if establishEditing, let field = alert.accessoryView as? NSTextField, field.currentEditor() == nil {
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

private struct RenameFilenameCase: Sendable {
    let name: String
    var directory = false
    var package = false
    var symlink = false
    let length: Int

    static let cases: [Self] = [
        .init(name: "Report.txt", length: 6),
        .init(name: "archive.tar.gz", length: 11),
        .init(name: "README", length: 6),
        .init(name: ".profile", length: 8),
        .init(name: "Report.", length: 7),
        .init(name: "Folder.txt", directory: true, length: 10),
        .init(name: "Package.app", directory: true, package: true, length: 11),
        .init(name: "\u{1F4C4}.txt", length: 2),
        .init(name: "e\u{301}.txt", length: 2),
        .init(name: "報告.文書", length: 2),
        .init(name: ".profile.txt", length: 8),
        .init(name: "Link.txt", symlink: true, length: 4),
        .init(name: "LinkedFolder.txt", directory: true, symlink: true, length: 16)
    ]
}

@MainActor
private final class RenamePromptContext {
    let fixture: DetailsWidthFixture
    let sheet = RenameSelectionSheet()
    let blocker = RenameSelectionSheet()
    let preview = RenameSelectionPreview()
    var owner: ExplorerWindow?
    var galleries: [FileGalleryPreview] = []

    init() throws {
        fixture = try DetailsWidthFixture()
        sheet.establishEditing = false
        blocker.establishEditing = false
    }

    func prepare(_ sample: RenameFilenameCase) async throws -> ExplorerWindow {
        let read: DirectoryReadOperation = { _, _, receive in
            await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
        }
        let controller = fixture.window(commitFactory: {
            GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
        }, readDirectory: read, quickLookPanelAccess: QuickLookPanelAccess(
            create: { Issue.record("Name prompt must not create Quick Look"); return nil }, existing: { nil }),
            gitReader: { _ in nil })
        owner = controller
        controller.filePreview.availability = { self.preview.available($0) }
        controller.filePreview.makeContent = { self.preview.make($0, in: $1) }
        controller.fileCommandSheet = { self.sheet.present($0, parent: $1, completion: $2) }
        controller.browser.setAutomaticallyFitsDetailsColumns(false)
        let folder = fixture.root.appendingPathComponent("Accepted", isDirectory: true)
        controller.navigate(folder)
        await controller.listingTask?.value
        await controller.gitTask?.value
        controller.browser.viewMode = .gallery
        let gallery = try #require(renameSelectionViews(controller.browser.view)
            .compactMap { $0 as? FileGalleryPreview }.first)
        gallery.availability = { self.preview.available($0) }
        gallery.makeContent = { self.preview.make($0, in: $1) }
        gallery.iconForFile = { _ in nil }
        galleries.append(gallery)
        controller.browser.viewMode = .details
        let parent = try #require(controller.window)
        parent.orderFront(nil)
        let url = folder.appendingPathComponent(sample.name)
        let entry = FileEntry(url: url, id: url.path, name: sample.name,
            isDirectory: sample.directory, isPackage: sample.package, isSymbolicLink: sample.symlink,
            isPlaceholder: false, size: 1, modified: .distantPast, created: .distantPast,
            kind: "Cached entry", typeIdentifier: "public.data", tags: [])
        controller.browser.display([entry], directory: folder)
        controller.browser.select(urls: [url])
        try #require(controller.commandBrowser === controller.browser && controller.commandSelection == [entry])
        try #require(controller.commandRoute == .folder(folder.standardizedFileURL))
        try #require(controller.browser.acceptedColumnFolder == folder.standardizedFileURL)
        try #require(!controller.browser.isSuspended && !controller.browser.showingHome)
        return controller
    }

    func editor(fullName: String) throws -> NSTextView {
        let alert = try #require(sheet.alert)
        let parent = try #require(owner?.window)
        let field = try #require(alert.accessoryView as? NSTextField)
        try #require(sheet.parent === parent && parent.attachedSheet === alert.window)
        try #require(alert.window.sheetParent === parent && alert.window.isSheet)
        try #require(field.stringValue == fullName && field.accessibilityLabel() == "Name")
        try #require(alert.buttons.map(\.title) == ["Save", "Cancel"])
        try #require(alert.window.initialFirstResponder === field && field.window === alert.window)
        let editor = try #require(field.currentEditor() as? NSTextView)
        try #require(editor.isFieldEditor && editor.window === alert.window && editor.string == fullName)
        try #require(alert.window.firstResponder === editor && alert.window.fieldEditor(false, for: field) === editor)
        try #require((editor.delegate as AnyObject?) === field)
        return editor
    }

    func cleanup() async {
        await blocker.cleanup()
        await sheet.cleanup()
        if let owner {
            owner.cancelTagPreparation()
            await owner.drainTagPreparation()
            var tasks = [owner.listingTask, owner.gitTask, owner.browser.detailsFitTask,
                owner.browser.automaticDetailsFitTask].compactMap { $0 }
            tasks += Array(owner.address.folderTasks.values)
            let search = owner.scopedTagSearch
            fixture.track(search)
            let query = search.queryTask
            let queryOwner = search.queryOwner
            if let task = search.deliveryTask { tasks.append(task) }
            if let task = queryOwner?.pendingMetadataWork { tasks.append(task) }
            search.stop()
            queryOwner?.cancel()
            query?.cancel()
            owner.address.cancelPendingWork()
            owner.sidebar.cancelPendingNavigation()
            owner.browser.suspendFolderSurface()
            for task in tasks { task.cancel() }
            owner.filePreview.closePresentation()
            owner.filePreview.clearPreview()
            for gallery in galleries { gallery.clearPreview() }
            if let query { _ = await query.result }
            for task in tasks { await task.value }
            await owner.browser.gitCommitDetails.shutdown()
            owner.fileCommandSheet = { _, _, _ in Issue.record("Prompt after fixture cleanup") }
            owner.filePreview.makeContent = { _, _ in nil }
            owner.filePreview.availability = { _ in .local }
            for gallery in galleries {
                gallery.makeContent = { _, _ in nil }
                gallery.availability = { _ in .local }
            }
        }
        await fixture.cleanup()
    }
}

@MainActor
private func withRenamePrompt(_ sample: RenameFilenameCase = .init(name: "Report.txt", length: 6),
    _ body: @MainActor (RenamePromptContext, ExplorerWindow) async throws -> Void
) async throws {
    try #require(ProcessInfo.processInfo.environment["MAC_EXPLORER_APPKIT_TEST_HOST"] == "1")
    let context = try RenamePromptContext()
    do {
        let owner = try await context.prepare(sample)
        try await body(context, owner)
    } catch {
        await context.cleanup()
        throw error
    }
    await context.cleanup()
}

extension AppKitWindowTests.RenameSelectionTests {
    @Test(arguments: RenameFilenameCase.cases, [false, true])
    fileprivate func filenameRulesUseFullCachedNameAndUTF16(_ sample: RenameFilenameCase, _ hideExtensions: Bool) async throws {
        try await withRenamePrompt(sample) { c, owner in
            UserDefaults.standard.set(hideExtensions, forKey: "hideExtensions")
            c.fixture.defaults.set(hideExtensions, forKey: "hideExtensions")
            let selected = owner.commandSelection
            let history = owner.history
            let options = owner.options
            owner.renameItem(nil)
            let editor = try c.editor(fullName: sample.name)
            try #require(c.sheet.alert?.messageText == "Rename \(sample.name)")
            try #require(owner.commandSelection == selected && owner.history == history && owner.options == options)
            try #require(c.fixture.application.operationTask == nil && c.fixture.application.undoStack.isEmpty)
            #expect(editor.selectedRange() == NSRange(location: 0, length: sample.length))
            let alert = try #require(c.sheet.alert)
            await c.sheet.dismiss { alert.buttons[1].performClick(nil) }
            #expect(c.sheet.responses == [.alertSecondButtonReturn])
            #expect(owner.commandSelection == selected && owner.history == history && owner.options == options)
            #expect(c.fixture.application.operationTask == nil && c.fixture.application.undoStack.isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func creationPromptsStillSelectCompleteDefaultName(_ folder: Bool) async throws {
        try await withRenamePrompt { c, owner in
            if folder { owner.newFolder(nil) } else { owner.newFile(nil) }
            let initial = folder ? "Untitled Folder" : FileTemplate.text.filename
            let editor = try c.editor(fullName: initial)
            #expect(editor.selectedRange() == NSRange(location: 0, length: initial.utf16.count))
            let alert = try #require(c.sheet.alert)
            await c.sheet.dismiss { alert.buttons[1].performClick(nil) }
            #expect(c.sheet.responses == [.alertSecondButtonReturn])
            #expect(c.fixture.application.operationTask == nil && c.fixture.application.undoStack.isEmpty)
        }
    }

    @Test func queuedRenameSelectsOnPresentationAndDoesNotReapplyAfterEditing() async throws {
        try await withRenamePrompt { c, owner in
            let parent = try #require(owner.window)
            let blocker = NSAlert()
            blocker.messageText = "Owned blocking sheet"
            blocker.addButton(withTitle: "Cancel")
            c.blocker.present(blocker, parent: parent) { _ in }
            try #require(parent.attachedSheet === blocker.window)
            owner.renameItem(nil)
            let alert = try #require(c.sheet.alert)
            let field = try #require(alert.accessoryView as? NSTextField)
            try #require(parent.attachedSheet === blocker.window && parent.attachedSheet !== alert.window)
            try #require(field.currentEditor() == nil)
            // Observe the owned parent's real queue transition without focusing the hidden field.
            let arrived = await withCheckedContinuation { (ready: CheckedContinuation<Bool, Never>) in
                let observer = RenameQueuedSheetArrival(parent: parent, sheet: alert.window, ready: ready)
                observer.start()
                parent.endSheet(blocker.window, returnCode: .alertSecondButtonReturn)
            }
            try #require(arrived, "Queued rename sheet must begin within five seconds")
            let editor = try c.editor(fullName: "Report.txt")
            try #require(editor.selectedRange() == NSRange(location: 0, length: 6))
            let renameField = try #require(field as? RenameNameField)
            try #require(renameField.initialSelection == nil)
            editor.insertText("Changed", replacementRange: editor.selectedRange())
            try #require(editor.string == "Changed.txt")
            let editedRange = NSRange(location: 2, length: 0)
            editor.setSelectedRange(editedRange)
            #expect(editor.selectedRange() == editedRange)
            try #require(alert.window.makeFirstResponder(alert.buttons[1]))
            try #require(alert.window.makeFirstResponder(field))
            let returned = try c.editor(fullName: "Changed.txt")
            #expect(renameField.initialSelection == nil)
            #expect(returned.selectedRange() == NSRange(location: 0, length: "Changed.txt".utf16.count))
            #expect(field.stringValue == "Changed.txt")
            await c.sheet.dismiss { alert.buttons[1].performClick(nil) }
            #expect(c.blocker.responses == [.alertSecondButtonReturn])
            #expect(c.sheet.responses == [.alertSecondButtonReturn])
            #expect(parent.sheets.isEmpty && c.fixture.application.operationTask == nil)
            #expect(c.fixture.application.undoStack.isEmpty)
        }
    }

    @Test func staleSaveDoesNotStartRenameOperation() async throws {
        try await withRenamePrompt { c, owner in
            owner.renameItem(nil)
            _ = try c.editor(fullName: "Report.txt")
            let alert = try #require(c.sheet.alert)
            owner.navigate(c.fixture.root.appendingPathComponent("Different", isDirectory: true))
            await owner.listingTask?.value
            await owner.gitTask?.value
            await c.sheet.dismiss { alert.buttons[0].performClick(nil) }
            #expect(c.sheet.responses == [.alertFirstButtonReturn])
            #expect(c.fixture.application.operationTask == nil && !c.fixture.application.isOperating)
            #expect(c.fixture.application.undoStack.isEmpty)
        }
    }
}

@MainActor
private final class RenameQueuedSheetArrival {
    let parent: NSWindow
    let sheet: NSWindow
    var ready: CheckedContinuation<Bool, Never>?
    var token: NSObjectProtocol?
    var deadline: Timer?

    init(parent: NSWindow, sheet: NSWindow, ready: CheckedContinuation<Bool, Never>) {
        self.parent = parent
        self.sheet = sheet
        self.ready = ready
    }

    func start() {
        let timer = Timer(timeInterval: 5, repeats: false) { [self] _ in
            MainActor.assumeIsolated { finish(false) }
        }
        deadline = timer
        RunLoop.main.add(timer, forMode: .common)
        token = NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification,
            object: parent, queue: .main) { [self] _ in
            MainActor.assumeIsolated {
                // Let AppKit finish installing initialFirstResponder in this presentation turn.
                DispatchQueue.main.async {
                    if self.parent.attachedSheet === self.sheet { self.finish(true) }
                }
            }
        }
    }

    private func finish(_ arrived: Bool) {
        guard let ready else { return }
        self.ready = nil
        deadline?.invalidate()
        deadline = nil
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
        ready.resume(returning: arrived)
    }
}
