import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private func contextRenameViews(_ view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { contextRenameViews($0) }
}

@MainActor
private final class ContextRenameContent {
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
private final class ContextRenameSheets {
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
struct ContextRenameTests {
    // D98 packet pin 37506839: MIT factory 100b0aa builds one Rename command;
    // MIT builder 0a575f0 and action 22ce69b preserve selection-based dispatch.
    // MPL-2.0 host 374835c renders primary commands separately. This asserts
    // the base common-command concept, not Windows shell-menu parity.
    // Menu construction still queries native Open With/terminal/icon metadata
    // for owned URLs and the system app catalog; physical input is not covered.
    @Test(arguments: [false, true], FileBrowser.ViewMode.allCases)
    func ownedContextMenuHasOneCommonRename(_ secondary: Bool, mode: FileBrowser.ViewMode) async throws {
        try #require(ProcessInfo.processInfo.environment["MAC_EXPLORER_APPKIT_TEST_HOST"] == "1")
        try await withDetailsWidthFixture { fixture in
            let sheets = ContextRenameSheets()
            let preview = ContextRenameContent()
            let galleryContent = ContextRenameContent()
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
                    create: { Issue.record("Context Rename must not create Quick Look"); return nil },
                    existing: { nil }), gitReader: { _ in nil })
                owner = controller
                controller.filePreview.availability = { preview.available($0) }
                controller.filePreview.makeContent = { preview.make($0, in: $1) }
                controller.fileApplicationOpen = { _, _, _ in
                    Issue.record("Context Rename must not launch an application")
                }
                controller.fileApplicationPicker = { _, _, _ in
                    Issue.record("Context Rename must not open an application picker")
                }
                controller.fileApplicationSetDefault = { _, _, _ in
                    Issue.record("Context Rename must not change a default application")
                }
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
                    let gallery = try #require(contextRenameViews(browser.view)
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
                @MainActor func batchForm(_ presentation: ContextRenameSheets.Presentation) throws {
                    let alert = presentation.alert
                    try #require(presentation.parent === parent && parent.attachedSheet === alert.window)
                    try #require(alert.window.sheetParent === parent && alert.window.isSheet)
                    try #require(alert.messageText == "Rename 2 Items" && alert.buttons.map(\.title) == ["Rename", "Cancel"])
                    let accessory = try #require(alert.accessoryView)
                    let fields = contextRenameViews(accessory).compactMap { $0 as? NSTextField }.filter(\.isEditable)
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
                    let output = try #require(contextRenameViews(accessory).compactMap { $0 as? NSTextView }
                        .first { $0.accessibilityLabel() == "Rename preview: original and new names" })
                    try #require(output.string == selection.map { "\($0.url.lastPathComponent) → \($0.url.lastPathComponent)" }.joined(separator: "\n"))
                    try #require(!alert.buttons[0].isEnabled)
                    try unchanged()
                }

                let commonAction = #selector(ExplorerWindow.renameItem(_:))
                let batchAction = #selector(ExplorerWindow.batchRenameItems(_:))
                let menu: NSMenu
                // Columns uses the current table; historical column hosts are outside Phase A.
                if [.icons, .list, .tiles].contains(mode) {
                    try #require(browser.collection.window === parent && !browser.collection.isHiddenOrHasHiddenAncestor)
                    let index = try #require(browser.collection.selectionIndexPaths.first)
                    try #require(browser.collection.prepareContext != nil)
                    browser.collection.prepareContext?(index)
                    menu = try #require(browser.collection.menu)
                } else {
                    try #require(browser.table.window === parent && !browser.table.isHiddenOrHasHiddenAncestor)
                    let row = try #require(browser.table.selectedRowIndexes.first)
                    try #require(browser.table.prepareContext != nil)
                    browser.table.prepareContext?(row)
                    menu = try #require(browser.table.menu)
                }
                try #require(browser.selected == selection && browser.selected.count == 2)
                try #require(menu.delegate === browser)
                menu.delegate?.menuNeedsUpdate?(menu)
                menu.update()
                try #require(browser.selected == selection && controller.commandSelection.count == 2)
                try unchanged()
                let commonItems = menu.items.filter { $0.action == commonAction }
                try #require(commonItems.count == 1)
                let rename = try #require(commonItems.first)
                try #require(rename.title == "Rename…" && rename.target === controller && rename.isEnabled)
                let aliases = menu.items.filter { $0.action == batchAction }
                for alias in aliases {
                    try #require(alias.title == "Rename Selected Items…" && alias.target === controller && alias.isEnabled)
                }
                let mountedItems = menu.items
                let normalized = menu.items.filter { $0.action != batchAction }
                let expected: [(String, Selector?)] = [
                    ("Open", #selector(ExplorerWindow.openSelection(_:))), ("Open With", nil),
                    ("Quick Look", #selector(ExplorerWindow.quickLook(_:))),
                    ("Get Info", #selector(ExplorerWindow.showProperties(_:))),
                    ("Share…", #selector(ExplorerWindow.shareItems(_:))), ("Tags", nil), ("", nil),
                    ("Cut", #selector(ExplorerWindow.cut(_:))), ("Copy", #selector(ExplorerWindow.copy(_:))),
                    ("Paste", #selector(ExplorerWindow.paste(_:))), ("Rename…", commonAction),
                    ("Duplicate", #selector(ExplorerWindow.duplicateItems(_:))),
                    ("Move to Trash…", #selector(ExplorerWindow.trashItems(_:))),
                    ("Compress to ZIP", #selector(ExplorerWindow.compressItems(_:))),
                    ("Copy Path", #selector(ExplorerWindow.copyPath(_:))),
                    ("Show in Finder", #selector(ExplorerWindow.revealInFinder(_:))), ("", nil),
                    ("Open in Terminal", nil)
                ]
                try #require(normalized.map(\.title) == expected.map { $0.0 })
                try #require(normalized.map { $0.submenu == nil ? $0.action : nil } == expected.map { $0.1 })
                try #require(normalized.filter { $0.submenu == nil && $0.action != nil }.allSatisfy { $0.target === controller })
                try #require(normalized.filter(\.isSeparatorItem).count == 2)
                try #require(normalized.filter { $0.submenu != nil }.map(\.title) == ["Open With", "Tags", "Open in Terminal"])
                try #require(normalized.compactMap(\.submenu).allSatisfy { $0.supermenu === menu })
                try #require(sheets.presentations.isEmpty && sheets.responses.isEmpty)
                menu.performActionForItem(at: menu.index(of: rename))
                try #require(sheets.presentations.count == 1)
                let presentation = try #require(sheets.presentations.first)
                try batchForm(presentation)
                try await sheets.cancel(presentation)
                try #require(sheets.responses == [.alertSecondButtonReturn])
                try unchanged()
                for group in entries {
                    for entry in group { try #require(try Data(contentsOf: entry.url) == Data([65])) }
                }
                for (index, folder) in folders.enumerated() {
                    try #require(Set(try FileManager.default.contentsOfDirectory(at: folder,
                        includingPropertiesForKeys: nil)) == Set(entries[index].map(\.url)))
                }
                try #require(menu.items.map(ObjectIdentifier.init) == mountedItems.map(ObjectIdentifier.init))
                try #require(rename.target === controller && rename.action == commonAction && rename.isEnabled)
                try #require(normalized.map(\.title) == expected.map { $0.0 }
                    && normalized.map { $0.submenu == nil ? $0.action : nil } == expected.map { $0.1 })
                try #require(normalized.filter { $0.submenu == nil && $0.action != nil }.allSatisfy { $0.target === controller })
                try #require(normalized.compactMap(\.submenu).allSatisfy { $0.supermenu === menu })
                // Record the intended red only after the mounted common action and Cancel pass.
                let renameItems = menu.items.filter { $0.action == commonAction || $0.action == batchAction }
                #expect(renameItems.count == 1, "Item context must offer one common Rename operation")
                #expect(menu.items.filter { $0.action == batchAction }.isEmpty,
                    "The explicit batch alias belongs to the File menu, not item context")
            } catch {
                await drain()
                throw error
            }
            await drain()
        }
    }
}
}
