import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private func contextOriginViews(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { contextOriginViews($0) }
}

@MainActor
private final class ContextOriginWindow: NSWindow {
    var contextResponder: NSResponder?
    override var firstResponder: NSResponder? { contextResponder }
    override func orderFront(_ sender: Any?) {
        animationBehavior = .none
        super.orderFront(sender)
    }
}

@MainActor
private final class ContextOriginContent {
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
private final class ContextOriginSheets {
    struct Presentation {
        let alert: NSAlert
        let parent: NSWindow
    }
    private(set) var presentations: [Presentation] = []
    private(set) var responses: [NSApplication.ModalResponse] = []

    func present(_ alert: NSAlert, parent: NSWindow,
                 completion: @escaping @MainActor (NSApplication.ModalResponse) -> Void) {
        presentations.append(Presentation(alert: alert, parent: parent))
        alert.window.animationBehavior = .none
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
        let cancel = try #require(presentation.alert.buttons.first { $0.title == "Cancel" })
        cancel.performClick(nil)
        let completed = await waitForResponses(count)
        try #require(completed, "Drain the owned Cancel callback within two seconds")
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
        #expect(completed, "Drain all owned sheet callbacks before restoring fixture globals")
        for presentation in presentations { presentation.alert.window.orderOut(nil) }
    }
}

extension AppKitWindowTests {
@MainActor
struct ContextOriginTests {
    // D99 is a logical owner regression, not a confirmed physical-input defect.
    // Pinned BaseLayoutPage 6a4ba4b waits WhenAny(current, 500ms) plus 10ms;
    // this is bounded admission, not a guarantee. Opening passes SelectedItems
    // to the factory; Details XAML StackPanel_Loaded installs that item flyout.
    // Neither these sources nor AppKit menu documentation prove OS focus routing.
    @Test(arguments: [false, true], FileBrowser.ViewMode.allCases)
    func selectedInactiveContextAdmitsInstalledOrigin(_ secondary: Bool, mode: FileBrowser.ViewMode) async throws {
        try #require(ProcessInfo.processInfo.environment["MAC_EXPLORER_APPKIT_TEST_HOST"] == "1")
        try await withDetailsWidthFixture { fixture in
            let sheets = ContextOriginSheets()
            let preview = ContextOriginContent()
            let galleryContent = ContextOriginContent()
            var owner: ExplorerWindow?
            var galleries: [FileGalleryPreview] = []
            var originalWindow: NSWindow?
            var shell: NSViewController?
            var controlledWindow: ContextOriginWindow?

            @MainActor func drainAndRestore() async {
                await sheets.cleanup()
                if let owner {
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
                // Keep the mounted shell alive until all owned work has drained.
                if let window = controlledWindow {
                    window.contextResponder = nil
                    window.contentViewController = nil
                    window.contentView = nil
                    owner?.window = originalWindow
                    originalWindow?.contentViewController = shell
                    window.delegate = nil
                    window.close()
                }
            }

            do {
                let folders = try [fixture.folder("Primary"), fixture.folder("Companion")]
                let entries = try folders.enumerated().map { paneIndex, folder in
                    try ["First", "Second"].map { stem in
                        let name = "Pane\(paneIndex)-\(stem).txt"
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
                    create: { Issue.record("Context origin must not create Quick Look"); return nil },
                    existing: { nil }), gitReader: { _ in nil })
                owner = controller
                controller.filePreview.availability = { preview.available($0) }
                controller.filePreview.makeContent = { preview.make($0, in: $1) }
                controller.fileApplicationOpen = { _, _, _ in Issue.record("Unexpected application dispatch") }
                controller.fileApplicationPicker = { _, _, _ in Issue.record("Unexpected application picker") }
                controller.fileApplicationSetDefault = { _, _, _ in Issue.record("Unexpected default application change") }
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
                    let gallery = try #require(contextOriginViews(browser.view)
                        .compactMap { $0 as? FileGalleryPreview }.first)
                    gallery.availability = { galleryContent.available($0) }
                    gallery.makeContent = { galleryContent.make($0, in: $1) }
                    gallery.iconForFile = { galleryContent.icon($0) }
                    galleries.append(gallery)
                    browser.viewMode = mode
                }
                let original = try #require(controller.window)
                let content = try #require(original.contentViewController)
                originalWindow = original
                shell = content
                let parent = ContextOriginWindow(contentRect: NSRect(x: 0, y: 0, width: 1800, height: 900),
                    styleMask: [.borderless], backing: .buffered, defer: true)
                parent.isReleasedWhenClosed = false
                controlledWindow = parent
                original.contentViewController = nil
                parent.contentViewController = content
                controller.window = parent
                try #require(parent.windowController === controller && controller.window === parent)
                parent.orderFront(nil)
                try #require(parent.isVisible)
                try #require(controller.browser.view.window === parent && pane.browser.view.window === parent)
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
                let origin = secondary ? pane.browser : controller.browser
                let other = secondary ? controller.browser : pane.browser
                let originFolder = folders[secondary ? 1 : 0].standardizedFileURL
                let otherFolder = folders[secondary ? 0 : 1].standardizedFileURL
                if [.icons, .list, .tiles].contains(mode) { parent.contextResponder = origin.collection }
                else { parent.contextResponder = origin.table }
                let responder = try #require(parent.firstResponder as? NSView)
                try #require(responder.window === parent && responder.isDescendant(of: origin.view))
                if secondary { primary.activate?(); pane.activate?() }
                else { pane.activate?(); primary.activate?() }
                let selection = origin.selected
                let otherSelection = other.selected
                try #require(selection.count == 2 && otherSelection.count == 1)
                try #require(Set(selection.map(\.url)) == Set(entries[secondary ? 1 : 0].map(\.url)))
                try #require(Set(selection.map(\.url)).isDisjoint(with: Set(otherSelection.map(\.url))))
                try #require(controller.commandBrowser === origin && controller.commandSelection == selection)
                try #require(controller.inspector.entries == selection && controller.secondaryIsActive == secondary)
                let selections = [controller.browser.selected, pane.browser.selected]
                let histories = [controller.history, pane.history]
                let options = [controller.options, pane.options]
                let accepted = [controller.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder]
                let layouts = [controller.browser.viewMode, pane.browser.viewMode]
                let routes = [controller.history.location, pane.route]
                try #require(accepted == folders.map { $0.standardizedFileURL } && layouts == [mode, mode])
                try #require(controller.history.location == .folder(folders[0].standardizedFileURL)
                    && pane.route == .folder(folders[1].standardizedFileURL))
                let previewCounts = preview.counts
                let galleryCounts = galleryContent.counts

                @MainActor func unchanged() throws {
                    try #require(parent.windowController === controller && controller.window === parent)
                    try #require([controller.browser.selected, pane.browser.selected] == selections)
                    try #require([controller.history, pane.history] == histories && [controller.options, pane.options] == options)
                    try #require([controller.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder] == accepted)
                    try #require([controller.browser.viewMode, pane.browser.viewMode] == layouts)
                    try #require([controller.history.location, pane.route] == routes)
                    try #require(!controller.browser.showingHome && !pane.browser.showingHome
                        && !controller.browser.isSuspended && !pane.browser.isSuspended)
                    try #require(previewItem.isCollapsed && preview.counts == previewCounts && galleryContent.counts == galleryCounts)
                    try #require(!fixture.application.isOperating && fixture.application.operationTask == nil)
                    try #require(fixture.application.ejecting.isEmpty && fixture.application.undoStack.isEmpty)
                }
                @MainActor func preparedMenu() throws -> NSMenu {
                    let menu: NSMenu
                    if [.icons, .list, .tiles].contains(mode) {
                        try #require(origin.collection.window === parent && !origin.collection.isHiddenOrHasHiddenAncestor)
                        try #require(origin.collection.selectionIndexPaths.count == 2)
                        let index = try #require(origin.collection.selectionIndexPaths.first)
                        try #require(origin.collection.selectionIndexPaths.contains(index))
                        try #require(origin.collection.prepareContext != nil)
                        origin.collection.prepareContext?(index)
                        menu = try #require(origin.collection.menu)
                    } else {
                        // Columns covers only its current table, not historical hosts.
                        try #require(origin.table.window === parent && !origin.table.isHiddenOrHasHiddenAncestor)
                        try #require(origin.table.selectedRowIndexes.count == 2)
                        let row = try #require(origin.table.selectedRowIndexes.first)
                        try #require(origin.table.selectedRowIndexes.contains(row))
                        try #require(origin.table.prepareContext != nil)
                        origin.table.prepareContext?(row)
                        menu = try #require(origin.table.menu)
                    }
                    try #require(menu.delegate === origin)
                    menu.delegate?.menuNeedsUpdate?(menu)
                    menu.update()
                    return menu
                }
                @MainActor func commonRename(_ menu: NSMenu) throws -> NSMenuItem {
                    let items = menu.items.filter { $0.action == #selector(ExplorerWindow.renameItem(_:)) }
                    try #require(items.count == 1)
                    let item = try #require(items.first)
                    try #require(item.menu === menu && item.title == "Rename…"
                        && item.target === controller && item.isEnabled)
                    return item
                }
                @MainActor func sourcePreview(_ alert: NSAlert) -> String? {
                    guard let accessory = alert.accessoryView else { return nil }
                    return contextOriginViews(accessory).compactMap { $0 as? NSTextView }
                        .first { $0.accessibilityLabel() == "Rename preview: original and new names" }?.string
                }
                let expectedPreview = selection.map {
                    "\($0.url.lastPathComponent) → \($0.url.lastPathComponent)"
                }.joined(separator: "\n")
                try unchanged()
                try #require(parent.sheets.isEmpty && sheets.presentations.isEmpty)
                let positiveMenu = try preparedMenu()
                let positiveRename = try commonRename(positiveMenu)
                try #require(controller.commandBrowser === origin && controller.commandSelection == selection)
                positiveMenu.performActionForItem(at: positiveMenu.index(of: positiveRename))
                try #require(sheets.presentations.count == 1)
                let positive = try #require(sheets.presentations.first)
                try #require(positive.parent === parent && parent.attachedSheet === positive.alert.window)
                try #require(positive.alert.window.sheetParent === parent && positive.alert.window.isSheet)
                try #require(positive.alert.messageText == "Rename 2 Items")
                try #require(positive.alert.buttons.map(\.title) == ["Rename", "Cancel"])
                try #require(sourcePreview(positive.alert) == expectedPreview && !positive.alert.buttons[0].isEnabled)
                try await sheets.cancel(positive)
                try #require(sheets.responses == [.alertSecondButtonReturn])
                try unchanged()

                if secondary { primary.activate?() } else { pane.activate?() }
                try #require(controller.commandBrowser === other && controller.commandSelection == otherSelection)
                try #require(controller.secondaryIsActive == !secondary && controller.commandRoute == .folder(otherFolder))
                try #require(controller.inspector.entries == otherSelection && controller.fileCommandsAllowed)
                try #require(parent.firstResponder === responder)
                try unchanged()
                // No direct activation or synthesized selection delivery during this trigger.
                let menu = try preparedMenu()
                let rename = try commonRename(menu)
                try unchanged()
                #expect(controller.commandBrowser === origin, "Context must admit its installed origin owner")
                #expect(controller.commandSelection == selection, "Context must use the origin's two cached entries")
                #expect(controller.secondaryIsActive == secondary && controller.commandRoute == .folder(originFolder))
                #expect(controller.inspector.entries == selection, "Inspector must project the admitted origin")
                menu.performActionForItem(at: menu.index(of: rename))
                #expect(sheets.presentations.count == 2)
                if let actual = sheets.presentations.dropFirst().first {
                    try #require(actual.parent === parent && parent.attachedSheet === actual.alert.window)
                    try #require(actual.alert.window.sheetParent === parent && actual.alert.window.isSheet)
                    // Wrong-owner singleton is an expected red signature, never a fatal form prerequisite.
                    #expect(actual.alert.messageText == "Rename 2 Items", "Actual sheet title: \(actual.alert.messageText)")
                    #expect(sourcePreview(actual.alert) == expectedPreview,
                        "Actual source preview: \(sourcePreview(actual.alert) ?? "<none>")")
                    try await sheets.cancel(actual)
                }
                try #require(sheets.responses.count == sheets.presentations.count)
                try #require(sheets.responses.allSatisfy { $0 == .alertSecondButtonReturn } && parent.sheets.isEmpty)
                try unchanged()
                for (index, folder) in folders.enumerated() {
                    for entry in entries[index] { try #require(try Data(contentsOf: entry.url) == Data([65])) }
                    try #require(Set(try FileManager.default.contentsOfDirectory(at: folder,
                        includingPropertiesForKeys: nil)) == Set(entries[index].map(\.url)))
                }
            } catch {
                await drainAndRestore()
                throw error
            }
            await drainAndRestore()
        }
    }
}
}

@MainActor
private final class ContextOriginBFixture {
    let fixture: DetailsWidthFixture
    let folders: [URL]
    let entries: [[FileEntry]]
    let owner: ExplorerWindow
    let sheets = ContextOriginSheets()
    let preview = ContextOriginContent()
    let gallery = ContextOriginContent()
    var owners: [ExplorerWindow] = []
    var panes: [CompanionPane] = []
    var galleries: [FileGalleryPreview] = []
    var parent: ContextOriginWindow?
    var original: NSWindow?
    var shell: NSViewController?
    let read: DirectoryReadOperation = { _, _, receive in
        await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
    }

    init(_ fixture: DetailsWidthFixture) throws {
        self.fixture = fixture
        folders = try [fixture.folder("BPrimary"), fixture.folder("BCompanion")]
        entries = try folders.enumerated().map { index, folder in
            try ["First.txt", "Second.txt"].map { name in
                let url = folder.appendingPathComponent("Pane\(index)-\(name)")
                try Data([65]).write(to: url)
                return FileEntry(url: url, id: url.path, name: url.lastPathComponent,
                    isDirectory: false, isPackage: false, isSymbolicLink: false, isPlaceholder: false,
                    size: 1, modified: .distantPast, created: .distantPast,
                    kind: "Cached text file", typeIdentifier: "public.plain-text", tags: [])
            }
        }
        owner = fixture.window(commitFactory: {
            GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
        }, readDirectory: read, quickLookPanelAccess: QuickLookPanelAccess(
            create: { Issue.record("B must not create Quick Look"); return nil }, existing: { nil }),
            gitReader: { _ in nil })
        owners = [owner]
        install(owner)
    }

    func install(_ controller: ExplorerWindow) {
        controller.filePreview.availability = { [preview] in preview.available($0) }
        controller.filePreview.makeContent = { [preview] in preview.make($0, in: $1) }
        controller.fileCommandSheet = { [sheets] in sheets.present($0, parent: $1, completion: $2) }
        controller.fileApplicationOpen = { _, _, _ in Issue.record("Unexpected application dispatch") }
        controller.fileApplicationPicker = { _, _, _ in Issue.record("Unexpected application picker") }
        controller.fileApplicationSetDefault = { _, _, _ in Issue.record("Unexpected default application change") }
    }

    func prepareBrowser(_ browser: FileBrowser) throws {
        browser.setAutomaticallyFitsDetailsColumns(false)
        try #require(browser.entries.isEmpty && browser.selected.isEmpty)
        browser.viewMode = .gallery
        let content = try #require(contextOriginViews(browser.view).compactMap { $0 as? FileGalleryPreview }.first)
        content.availability = { [gallery] in gallery.available($0) }
        content.makeContent = { [gallery] in gallery.make($0, in: $1) }
        content.iconForFile = { [gallery] in gallery.icon($0) }
        galleries.append(content)
        browser.viewMode = .details
    }

    func prepare() async throws {
        owner.navigate(folders[0])
        await owner.listingTask?.value
        await owner.gitTask?.value
        owner.openCompanion(.folder(folders[1]), readDirectory: read)
        let pane = try #require(owner.companion)
        panes.append(pane)
        pane.address.readFolders = { _, _ in [] }
        await pane.task?.value
        await pane.gitTask?.value
        try prepareBrowser(owner.browser)
        try prepareBrowser(pane.browser)
        let original = try #require(owner.window)
        let shell = try #require(original.contentViewController)
        self.original = original
        self.shell = shell
        let parent = ContextOriginWindow(contentRect: NSRect(x: 0, y: 0, width: 1800, height: 900),
            styleMask: [.borderless], backing: .buffered, defer: true)
        self.parent = parent
        parent.isReleasedWhenClosed = false
        original.contentViewController = nil
        parent.contentViewController = shell
        owner.window = parent
        parent.orderFront(nil)
        try #require(parent.isVisible && parent.windowController === owner)
        try #require(owner.browser.view.window === parent && pane.browser.view.window === parent)
        try #require(owner.splits.splitViewItems.first { $0.viewController === owner.filePreview }?.isCollapsed == true)
        owner.browser.display(entries[0], directory: folders[0])
        pane.browser.display(entries[1], directory: folders[1])
        owner.browser.select(urls: entries[0].map(\.url))
        pane.browser.select(urls: [entries[1][0].url])
        try activatePrimary()
    }

    func activatePrimary() throws {
        let search = try #require(owner.search.searchField as? PaneSearchField)
        let activate = try #require(search.activate)
        activate()
    }

    func populatedMenu(_ browser: FileBrowser) throws -> NSMenu {
        let menu = try #require(browser.table.menu)
        try #require(menu.delegate === browser && browser.table.window != nil)
        menu.delegate?.menuNeedsUpdate?(menu)
        menu.update()
        try #require(!menu.items.isEmpty)
        return menu
    }

    func cleanup() async {
        await sheets.cleanup()
        for controller in owners {
            controller.cancelTagPreparation()
            await controller.drainTagPreparation()
            var tasks = [controller.listingTask, controller.gitTask,
                controller.browser.detailsFitTask, controller.browser.automaticDetailsFitTask,
                fixture.application.operationTask].compactMap { $0 }
            tasks += Array(controller.address.folderTasks.values)
            let controllerPanes = controller === owner ? panes : []
            let historicalBrowsers = controller.browser.children.compactMap { $0 as? FileBrowser }
            for browser in historicalBrowsers {
                tasks += [browser.detailsFitTask, browser.automaticDetailsFitTask].compactMap { $0 }
            }
            var searches = [controller.scopedTagSearch]
            for pane in controllerPanes {
                tasks += [pane.task, pane.gitTask, pane.browser.detailsFitTask,
                    pane.browser.automaticDetailsFitTask].compactMap { $0 }
                tasks += Array(pane.address.folderTasks.values)
                searches.append(pane.scopedTagSearch)
            }
            var queries: [Task<TagMetadataQuery.Result, any Error>] = []
            var queryOwners: [TagMetadataQuery] = []
            for search in searches {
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
            controller.browser.suspendFolderSurface()
            for pane in controllerPanes { pane.stop(); pane.browser.suspendFolderSurface() }
            for query in queryOwners { query.cancel() }
            for query in queries { query.cancel() }
            for task in tasks { task.cancel() }
            controller.filePreview.closePresentation()
            controller.filePreview.clearPreview()
            for content in galleries { content.clearPreview() }
            for query in queries { _ = await query.result }
            for task in tasks { await task.value }
            for pane in controllerPanes {
                await pane.drainGitStatus()
                await pane.browser.gitCommitDetails.shutdown()
            }
            await controller.browser.gitCommitDetails.shutdown()
            for browser in historicalBrowsers { await browser.gitCommitDetails.shutdown() }
        }
        if let parent {
            parent.contextResponder = nil
            parent.contentViewController = nil
            parent.contentView = nil
            owner.window = original
            original?.contentViewController = shell
            parent.delegate = nil
            parent.close()
        }
    }
}

@MainActor
private func withContextOriginB(_ body: @MainActor (ContextOriginBFixture) async throws -> Void) async throws {
    try #require(ProcessInfo.processInfo.environment["MAC_EXPLORER_APPKIT_TEST_HOST"] == "1")
    try await withDetailsWidthFixture { fixture in
        let context = try ContextOriginBFixture(fixture)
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

extension AppKitWindowTests.ContextOriginTests {
    @Test(arguments: ["detached", "foreign", "replaced", "stopped", "scoped", "closed"])
    func invalidOriginClearsPreviouslyPopulatedMenu(_ invalidation: String) async throws {
        try await withContextOriginB { c in
            let owner = c.owner
            let pane = try #require(owner.companion)
            let origin = invalidation == "scoped" || invalidation == "closed" ? owner.browser : pane.browser
            var menu = try c.populatedMenu(origin)
            let parent = try #require(c.parent)
            switch invalidation {
            case "detached": origin.view.removeFromSuperview()
            case "foreign":
                let foreign = c.fixture.window(commitFactory: {
                    GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
                }, readDirectory: c.read, quickLookPanelAccess: QuickLookPanelAccess(
                    create: { Issue.record("Foreign owner must not create Quick Look"); return nil }, existing: { nil }),
                    gitReader: { _ in nil })
                c.owners.append(foreign)
                c.install(foreign)
                foreign.navigate(c.folders[0])
                await foreign.listingTask?.value
                await foreign.gitTask?.value
                try c.prepareBrowser(foreign.browser)
                foreign.browser.display(c.entries[0], directory: c.folders[0])
                foreign.browser.select(urls: c.entries[0].map(\.url))
                menu = try c.populatedMenu(foreign.browser)
                foreign.browser.view.removeFromSuperview()
                parent.contentView?.addSubview(foreign.browser.view)
                try #require(foreign.browser.view.window === parent)
            case "replaced":
                owner.openCompanion(.folder(c.folders[1]), readDirectory: c.read)
                let replacement = try #require(owner.companion)
                c.panes.append(replacement)
                replacement.address.readFolders = { _, _ in [] }
                await replacement.task?.value
                await replacement.gitTask?.value
                try c.prepareBrowser(replacement.browser)
            case "stopped": pane.stop()
            case "scoped":
                let scope = try ScopedTagLocation(tag: "Owned", roots: [c.folders[0]])
                owner.navigate(.scopedTag(scope))
            default:
                try #require(c.fixture.application.applicationShouldTerminate(NSApp) == .terminateNow)
                owner.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: parent))
            }
            // Capture after invalidation: rejection must not change the surviving command owner.
            let browser = owner.commandBrowser
            let selection = owner.commandSelection
            let inspector = owner.inspector.entries
            let active = owner.secondaryIsActive
            let histories = [owner.history, pane.history]
            let options = [owner.options, pane.options]
            let selections = [owner.browser.selected, pane.browser.selected]
            let accepted = [owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder]
            let counts = [c.preview.counts, c.gallery.counts]
            try #require(!menu.items.isEmpty)
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
            #expect(menu.items.isEmpty)
            #expect(owner.commandBrowser === browser && owner.commandSelection == selection)
            #expect(owner.secondaryIsActive == active && owner.inspector.entries == inspector)
            #expect([owner.history, pane.history] == histories && [owner.options, pane.options] == options)
            #expect([owner.browser.selected, pane.browser.selected] == selections)
            #expect([owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder] == accepted)
            #expect([c.preview.counts, c.gallery.counts] == counts && c.sheets.presentations.isEmpty)
            #expect(!c.fixture.application.isOperating && c.fixture.application.operationTask == nil)
            #expect(c.fixture.application.ejecting.isEmpty && c.fixture.application.undoStack.isEmpty)
        }
    }

    @Test func mountedHistoricalChildKeepsExistingRootSelectionContract() async throws {
        try await withContextOriginB { c in
            let owner = c.owner
            let pane = try #require(owner.companion)
            let browser = owner.browser
            browser.viewMode = .columns
            c.fixture.defaults.set("columns", forKey: "defaultViewMode")
            let childFolder = c.folders[0].appendingPathComponent("Child", isDirectory: true)
            try FileManager.default.createDirectory(at: childFolder, withIntermediateDirectories: false)
            owner.navigate(childFolder)
            await owner.listingTask?.value
            await owner.gitTask?.value
            try #require(browser.viewMode == .columns)
            let historical = try #require(browser.children.compactMap { $0 as? FileBrowser }.first)
            try #require(historical !== browser && historical.view.isDescendant(of: browser.view))
            try #require(historical.view.window === c.parent && !historical.view.isHiddenOrHasHiddenAncestor)
            // The existing child callback projects file selection through root.columnSelection.
            // A file avoids introducing any historical-folder navigation policy.
            historical.select(urls: [c.entries[0][0].url])
            let selection = historical.selected
            try #require(selection == [c.entries[0][0]] && browser.selected == selection)
            let activateOther = try #require(pane.activate)
            activateOther()
            try #require(owner.commandBrowser === pane.browser)
            let histories = [owner.history, pane.history]
            let options = [owner.options, pane.options]
            let accepted = browser.acceptedColumnFolder
            let otherSelection = pane.browser.selected
            let counts = [c.preview.counts, c.gallery.counts]
            let menu = try #require(historical.collection.menu)
            try #require(menu.delegate === historical)
            let index = try #require(historical.collection.selectionIndexPaths.first)
            try #require(historical.collection.prepareContext != nil)
            historical.collection.prepareContext?(index)
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
            #expect(!menu.items.isEmpty && owner.commandBrowser === browser && !owner.secondaryIsActive)
            #expect(owner.commandSelection == selection && browser.selected == selection)
            #expect(owner.commandRoute == .folder(childFolder.standardizedFileURL))
            #expect(owner.inspector.entries == selection && historical.selected == selection)
            #expect([owner.history, pane.history] == histories && [owner.options, pane.options] == options)
            #expect(browser.acceptedColumnFolder == accepted && pane.browser.selected == otherSelection)
            menu.delegate?.menuNeedsUpdate?(menu)
            menu.update()
            #expect([c.preview.counts, c.gallery.counts] == counts && c.sheets.presentations.isEmpty)
        }
    }

    @Test func changedAndBlankCurrentColumnContextDoNotNavigate() async throws {
        try await withContextOriginB { c in
            let owner = c.owner
            let pane = try #require(owner.companion)
            let browser = owner.browser
            browser.viewMode = .columns
            let folder = c.folders[0].appendingPathComponent("ContextFolder", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let entry = FileEntry(url: folder, id: folder.path, name: "ContextFolder",
                isDirectory: true, isPackage: false, isSymbolicLink: false, isPlaceholder: false,
                size: 0, modified: .distantPast, created: .distantPast,
                kind: "Cached folder", typeIdentifier: "public.folder", tags: [])
            browser.display(c.entries[0] + [entry], directory: c.folders[0])
            browser.select(urls: [c.entries[0][0].url])
            let row = try #require(browser.entries.firstIndex { $0.url == folder })
            try #require(!browser.table.selectedRowIndexes.contains(row))
            let histories = [owner.history, pane.history]
            let options = [owner.options, pane.options]
            let accepted = browser.acceptedColumnFolder
            let otherSelection = pane.browser.selected
            let counts = [c.preview.counts, c.gallery.counts]
            let menu = try #require(browser.table.menu)
            let activateOther = try #require(pane.activate)
            for contextRow in [row, -1] {
                activateOther()
                try #require(owner.commandBrowser === pane.browser)
                try #require(browser.table.prepareContext != nil)
                browser.table.prepareContext?(contextRow)
                menu.delegate?.menuNeedsUpdate?(menu)
                menu.update()
                #expect(owner.commandBrowser === browser && !owner.secondaryIsActive)
                #expect(browser.selected == (contextRow < 0 ? [] : [entry]))
                #expect(owner.commandSelection == browser.selected && owner.inspector.entries == browser.selected)
                #expect(owner.commandRoute == .folder(c.folders[0].standardizedFileURL))
                #expect([owner.history, pane.history] == histories && [owner.options, pane.options] == options)
                #expect(browser.acceptedColumnFolder == accepted && pane.browser.selected == otherSelection)
                #expect(browser.viewMode == .columns && browser.children.compactMap { $0 as? FileBrowser }.isEmpty)
                #expect(menu.items.contains { $0.action == #selector(ExplorerWindow.renameItem(_:)) } == (contextRow >= 0))
                menu.delegate?.menuNeedsUpdate?(menu)
                menu.update()
                #expect([c.preview.counts, c.gallery.counts] == counts && c.sheets.presentations.isEmpty)
                #expect(!c.fixture.application.isOperating && c.fixture.application.undoStack.isEmpty)
            }
        }
    }
}
