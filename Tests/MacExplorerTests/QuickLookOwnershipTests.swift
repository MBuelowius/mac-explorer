import AppKit
import QuickLookUI
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private final class OwnershipPanel: NSObject, QuickLookPanel {
    var isVisible = false
    // Logical authority is set only by tests, never inferred from dataSource or focus.
    var currentController: Any!
    var dataSource: (any QLPreviewPanelDataSource)! { didSet { dataSourceWrites += 1 } }
    var delegate: AnyObject! { didSet { delegateWrites += 1 } }
    var dataSourceWrites = 0
    var delegateWrites = 0
    var reloads = 0
    var shows = 0
    var hides = 0
    var published: [URL] = []
    var counts: [Int] { [dataSourceWrites, delegateWrites, reloads, shows, hides] }

    func reloadData() {
        reloads += 1
        guard let dataSource else { published = []; return }
        published = (0..<dataSource.numberOfPreviewItems(in: nil)).compactMap {
            dataSource.previewPanel(nil, previewItemAt: $0)?.previewItemURL
        }
    }
    func makeKeyAndOrderFront(_ sender: Any?) { shows += 1 }
    func orderOut(_ sender: Any?) { hides += 1 }

    func releaseReferences() {
        currentController = nil
        dataSource = nil
        delegate = nil
    }
}

@MainActor
private final class OwnershipPanelAccess {
    let panel = OwnershipPanel()
    var exists = false
    var creates = 0
    var lookups = 0
    var access: QuickLookPanelAccess {
        QuickLookPanelAccess(create: { [self] in
            creates += 1
            exists = true
            return panel
        }, existing: { [self] in
            lookups += 1
            return exists ? panel : nil
        })
    }
}

@MainActor
private final class OwnershipPreview {
    var reads: [URL] = []
    var loads: [URL] = []
    var closes = 0
    var views: [NSView] = []
    func install(on owner: ExplorerWindow) {
        owner.filePreview.availability = { [self] in reads.append($0); return .local }
        owner.filePreview.makeContent = { [self] url, container in
            loads.append(url)
            let view = NSView()
            views.append(view)
            container.addSubview(view)
            return QuickLookPreviewContent(view: view) { [self] in closes += 1 }
        }
    }
}

@MainActor
private func ownershipLabels(_ view: NSView) -> [String] {
    let labels = (view as? NSTextField).map { [$0.stringValue] } ?? []
    return labels + view.subviews.flatMap { ownershipLabels($0) }
}

@MainActor
private final class OwnershipContext {
    let fixture: DetailsWidthFixture
    let access = OwnershipPanelAccess()
    var windows: [ExplorerWindow] = []
    var previews: [OwnershipPreview] = []
    var entries: [FileEntry] = []
    var folders: [URL] = []
    var tasks: [Task<Void, Never>] = []
    var queries: [Task<TagMetadataQuery.Result, any Error>] = []
    var queryOwners: [TagMetadataQuery] = []

    init() throws { fixture = try DetailsWidthFixture() }

    func prepare(secondary: Bool) async throws {
        fixture.defaults.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
        for index in 0..<2 {
            let folder = try fixture.folder("Owner\(index)")
            folders.append(folder)
            let url = folder.appendingPathComponent("Cached\(index).txt")
            let entry = FileEntry(url: url, id: url.path, name: url.lastPathComponent,
                isDirectory: false, isPackage: false, isSymbolicLink: false, isPlaceholder: false,
                size: 12, modified: .distantPast, created: .distantPast,
                kind: "Cached fixture", typeIdentifier: "public.data", tags: [])
            entries.append(entry)
            let source = fixture.listing()
            let owner = fixture.window(listing: source, commitFactory: {
                GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
            }, quickLookPanelAccess: access.access, gitReader: { _ in nil })
            windows.append(owner)
            let preview = OwnershipPreview()
            previews.append(preview)
            preview.install(on: owner)
            owner.browser.setAutomaticallyFitsDetailsColumns(false)
            if secondary {
                owner.openCompanion(.folder(folder), readDirectory: source.operation)
                let pane = try #require(owner.companion)
                pane.address.readFolders = { _, _ in [] }
                pane.browser.setAutomaticallyFitsDetailsColumns(false)
            } else { owner.navigate(folder) }
            let request = await source.next()
            await request.deliver([entry], finished: true)
            request.finish()
            if secondary {
                await owner.companion?.task?.value
                await owner.companion?.gitTask?.value
                owner.companion?.activate?()
            } else {
                await owner.listingTask?.value
                await owner.gitTask?.value
                (owner.search.searchField as? PaneSearchField)?.activate?()
            }
            owner.commandBrowser.select(urls: [url])
            fixture.defaults.set(true, forKey: "showPreviewPane")
            owner.applyPresentationSettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "showPreviewPane")
            try #require(owner.commandSelection == [entry])
            try #require(owner.inspector.entries == [entry])
            try #require(owner.commandRoute == .folder(folder))
            try #require(owner.commandBrowser.acceptedColumnFolder == folder)
            try #require(ownershipLabels(owner.filePreview.view).contains(entry.name))
            try #require(!preview.loads.isEmpty && preview.reads.allSatisfy { $0 == url })
            try #require(preview.loads.allSatisfy { $0 == url })
            try #require(preview.views.filter { $0.superview != nil }.count == 1)
        }
        // Window construction and selection must never create the shared panel.
        try #require(access.creates == 0 && access.panel.counts == [0, 0, 0, 0, 0])
    }

    func publish(_ index: Int) throws {
        let owner = windows[index]
        let before = access.panel.counts
        let creates = access.creates
        let lookups = access.lookups
        access.panel.currentController = owner
        owner.quickLook(nil)
        try #require(access.creates == creates + 1 && access.lookups == lookups)
        try #require(access.panel.counts == [before[0] + 1, before[1] + 1, before[2] + 1, before[3] + 1, before[4]])
        try #require(access.panel.currentController as AnyObject? === owner)
        try #require(access.panel.dataSource === owner && access.panel.delegate === owner)
        try #require(access.panel.published == [entries[index].url])
        try #require(owner.numberOfPreviewItems(in: nil) == 1)
        try #require(owner.previewPanel(nil, previewItemAt: 0)?.previewItemURL == entries[index].url)
    }

    // Capture before route/close boundaries discard task handles.
    func retainWork() {
        for owner in windows {
            tasks += [owner.listingTask, owner.gitTask, owner.companion?.task, owner.companion?.gitTask,
                owner.browser.detailsFitTask, owner.browser.automaticDetailsFitTask,
                owner.companion?.browser.detailsFitTask, owner.companion?.browser.automaticDetailsFitTask].compactMap { $0 }
            tasks += Array(owner.address.folderTasks.values)
            if let pane = owner.companion { tasks += Array(pane.address.folderTasks.values) }
            for search in [owner.scopedTagSearch] + (owner.companion.map { [$0.scopedTagSearch] } ?? []) {
                fixture.track(search)
                if let query = search.queryTask { queries.append(query) }
                if let delivery = search.deliveryTask { tasks.append(delivery) }
                if let query = search.queryOwner {
                    queryOwners.append(query)
                    if let metadata = query.pendingMetadataWork { tasks.append(metadata) }
                }
            }
        }
    }

    func close(_ index: Int) throws {
        retainWork()
        // Logical close admission only: avoid remove's untracked tab-header Task.
        // This calls the decision method, never NSApp termination or native QL callbacks.
        try #require(fixture.application.ejecting.isEmpty && !fixture.application.isOperating)
        try #require(fixture.application.applicationShouldTerminate(NSApp) == .terminateNow)
        let owner = windows[index]
        owner.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: owner.window))
        try #require(owner.isClosed && !fixture.application.controllers.contains { $0 === owner })
    }

    func cleanup() async {
        retainWork()
        for owner in windows {
            owner.cancelTagPreparation()
            owner.scopedTagSearch.stop()
            owner.companion?.scopedTagSearch.stop()
            owner.filePreview.clearPreview()
        }
        for query in queryOwners { query.cancel() }
        for query in queries { query.cancel() }
        for task in tasks { task.cancel() }
        for query in queries { _ = await query.result }
        for task in tasks { await task.value }
        await fixture.cleanup()
        // Keep fake access installed through teardown; break its strong owner references only after drain.
        access.panel.releaseReferences()
    }
}

@MainActor
private func withOwnershipContext(secondary: Bool,
    _ body: @MainActor (OwnershipContext) async throws -> Void) async throws {
    let context = try OwnershipContext()
    do {
        try await context.prepare(secondary: secondary)
        try await body(context)
    } catch {
        await context.cleanup()
        throw error
    }
    await context.cleanup()
}

extension AppKitWindowTests {
@Suite @MainActor
struct QuickLookOwnershipTests {
    @Test(arguments: [false, true])
    func explicitCommandPublishesCachedSelectionAndEmptyCommandDoesNotCreate(_ secondary: Bool) async throws {
        try await withOwnershipContext(secondary: secondary) { c in
            let a = c.windows[0]
            let history = a.history
            try c.publish(0)
            #expect(a.commandSelection == [c.entries[0]] && a.history == history)
            a.commandBrowser.select(urls: [])
            let creates = c.access.creates
            let counts = c.access.panel.counts
            a.quickLook(nil)
            #expect(c.access.creates == creates && c.access.panel.counts == counts)
            #expect(a.numberOfPreviewItems(in: nil) == 0)
        }
    }

    @Test(arguments: [false, true], ["clear", "close", "scoped"])
    func otherWindowCleanupClearsPrivatePresentationWithoutHidingController(_ secondary: Bool, _ action: String) async throws {
        try await withOwnershipContext(secondary: secondary) { c in
            try c.publish(1)
            try c.publish(0)
            let a = c.windows[0], b = c.windows[1]
            let aHistory = a.history, bHistory = b.history
            let selection = b.commandBrowser.selected
            let counts = c.access.panel.counts
            let creates = c.access.creates
            let aLoads = c.previews[0].loads
            c.retainWork()
            switch action {
            case "close": try c.close(1)
            case "scoped":
                let scope = try ScopedTagLocation(tag: "Fixture", roots: [c.folders[1]])
                if secondary { b.companion?.navigate(.scopedTag(scope)) }
                else { b.navigate(.scopedTag(scope)) }
                c.retainWork()
                #expect(b.commandRoute == .scopedTag(scope))
            default: b.clearFilePresentation()
            }
            #expect(b.numberOfPreviewItems(in: nil) == 0)
            #expect(b.inspector.entries.isEmpty)
            #expect(ownershipLabels(b.filePreview.view).contains("Select a file to preview"))
            #expect(c.previews[1].views.allSatisfy { $0.superview == nil })
            #expect(c.previews[1].closes == c.previews[1].loads.count)
            #expect(c.access.creates == creates)
            // Intended red on A0: B currently orders out A's singleton panel.
            #expect(c.access.panel.counts == counts)
            #expect(c.access.panel.currentController as AnyObject? === a)
            #expect(c.access.panel.dataSource === a && c.access.panel.delegate === a)
            #expect(c.access.panel.published == [c.entries[0].url])
            #expect(a.numberOfPreviewItems(in: nil) == 1 && a.history == aHistory)
            #expect(a.commandSelection == [c.entries[0]] && c.previews[0].loads == aLoads)
            if action != "scoped" {
                #expect(b.history == bHistory)
                #expect((secondary ? b.companion?.browser : b.browser)?.selected == selection)
            }
            let after = c.access.panel.counts
            b.releaseVolume(c.folders[1])
            #expect(c.access.panel.counts == after && c.access.creates == creates)
        }
    }

    @Test(arguments: [false, true], ["other", "own", "nil", "absent"])
    func cleanupAuthorityUsesCurrentControllerDespiteOpposingDataSource(_ secondary: Bool, _ authority: String) async throws {
        try await withOwnershipContext(secondary: secondary) { c in
            try c.publish(0)
            let a = c.windows[0], b = c.windows[1]
            let panel = c.access.panel
            panel.currentController = authority == "nil" ? nil : (authority == "own" ? a : b)
            panel.dataSource = authority == "own" ? b : a
            panel.delegate = b
            if authority == "absent" { c.access.exists = false }
            let counts = panel.counts
            let creates = c.access.creates
            let lookups = c.access.lookups
            let history = a.history
            let selection = a.commandBrowser.selected
            a.clearFilePresentation()
            #expect(a.numberOfPreviewItems(in: nil) == 0 && a.inspector.entries.isEmpty)
            #expect(panel.hides == counts[4] + (authority == "own" ? 1 : 0))
            #expect(Array(panel.counts.prefix(4)) == Array(counts.prefix(4)))
            #expect(c.access.creates == creates && c.access.lookups == lookups + 1)
            #expect(a.history == history && a.commandBrowser.selected == selection)
            #expect(panel.dataSource === (authority == "own" ? b : a) && panel.delegate === b)
            #expect(panel.currentController as AnyObject? === (authority == "nil" ? nil : (authority == "own" ? a : b)))
        }
    }

    @Test(arguments: [false, true], ["takeover", "own", "absent", "nil"])
    func cachedVolumeReleaseHonorsControllerAndNeverCreates(_ secondary: Bool, _ authority: String) async throws {
        try await withOwnershipContext(secondary: secondary) { c in
            try c.publish(0)
            let a = c.windows[0], b = c.windows[1]
            if authority == "takeover" {
                try c.publish(1)
                // Stale dataSource A must not override B's independently assigned authority.
                c.access.panel.dataSource = a
            } else if authority == "own" { c.access.panel.dataSource = b }
            else { c.access.panel.currentController = nil }
            if authority == "absent" { c.access.exists = false }
            let counts = c.access.panel.counts
            let creates = c.access.creates
            let aHistory = a.history, bHistory = b.history
            let lookups = c.access.lookups
            c.retainWork()
            a.releaseVolume(c.folders[0])
            #expect(a.numberOfPreviewItems(in: nil) == 0)
            #expect(c.access.creates == creates && c.access.lookups == lookups + 1)
            #expect(c.access.panel.hides == counts[4] + (authority == "own" ? 1 : 0))
            #expect(Array(c.access.panel.counts.prefix(4)) == Array(counts.prefix(4)))
            #expect(a.history == aHistory && b.history == bHistory)
            #expect(a.commandSelection == [c.entries[0]] && b.commandSelection == [c.entries[1]])
            if authority == "takeover" {
                #expect(c.access.panel.currentController as AnyObject? === b)
                #expect(c.access.panel.published == [c.entries[1].url])
                #expect(b.numberOfPreviewItems(in: nil) == 1)
            }
            let after = c.access.panel.counts
            a.releaseVolume(c.folders[0])
            #expect(c.access.panel.counts == after && c.access.creates == creates)
        }
    }

    @Test(arguments: [false, true], ["closed", "scoped"])
    func closedAndScopedCommandsNeverCreateAndAbsentClearDoesNotCreate(_ secondary: Bool, _ route: String) async throws {
        try await withOwnershipContext(secondary: secondary) { c in
            let a = c.windows[0]
            a.clearFilePresentation()
            #expect(c.access.creates == 0 && !c.access.exists)
            #expect(c.access.panel.counts == [0, 0, 0, 0, 0])
            // Restore a cached private URL before closing or entering the scoped route.
            try c.publish(0)
            c.retainWork()
            if route == "closed" { try c.close(0) }
            else {
                let scope = try ScopedTagLocation(tag: "Fixture", roots: [c.folders[0]])
                if secondary { a.companion?.navigate(.scopedTag(scope)) }
                else { a.navigate(.scopedTag(scope)) }
                c.retainWork()
            }
            #expect(a.numberOfPreviewItems(in: nil) == 0 && a.inspector.entries.isEmpty)
            let creates = c.access.creates
            let counts = c.access.panel.counts
            a.quickLook(nil)
            #expect(c.access.creates == creates && c.access.panel.counts == counts)
            #expect(!a.fileCommandsAllowed && a.commandSelection.isEmpty)
            c.access.exists = false
            a.clearFilePresentation()
            a.releaseVolume(c.folders[0])
            #expect(c.access.creates == creates && c.access.panel.counts == counts)
        }
    }
}
}
