import AppKit
import QuickLookUI
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private final class SelectionPanel: NSObject, QuickLookPanel {
    var isVisible = false
    var currentController: Any!
    var dataSource: (any QLPreviewPanelDataSource)! { didSet { dataSourceWrites += 1 } }
    var delegate: AnyObject! { didSet { delegateWrites += 1 } }
    var dataSourceWrites = 0
    var delegateWrites = 0
    var reloads = 0
    var shows = 0
    var hides = 0
    var publications: [[URL]] = []
    var published: [URL] { publications.last ?? [] }
    var writesAndOrders: [Int] { [dataSourceWrites, delegateWrites, shows, hides] }

    func reloadData() {
        reloads += 1
        guard let dataSource else { publications.append([]); return }
        publications.append((0..<dataSource.numberOfPreviewItems(in: nil)).compactMap {
            dataSource.previewPanel(nil, previewItemAt: $0)?.previewItemURL
        })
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
private final class SelectionPanelAccess {
    let panel = SelectionPanel()
    var exists = false
    var creates = 0
    var access: QuickLookPanelAccess {
        QuickLookPanelAccess(create: { [self] in
            creates += 1
            exists = true
            return panel
        }, existing: { [self] in exists ? panel : nil })
    }
}

@MainActor
private func selectionDescendants(_ view: NSView) -> [NSView] {
    view.subviews.flatMap { [$0] + selectionDescendants($0) }
}

@MainActor
private final class SelectionPreview {
    var reads: [URL] = []
    var loads: [URL] = []
    var icons: [String] = []
    var closes = 0
    func install(_ pane: FilePreviewPane) {
        pane.availability = { [self] in reads.append($0); return .local }
        pane.makeContent = { [self] url, container in
            loads.append(url)
            return make(in: container)
        }
    }
    func install(_ gallery: FileGalleryPreview) {
        gallery.availability = { [self] in reads.append($0); return .local }
        gallery.iconForFile = { [self] in icons.append($0); return nil }
        gallery.makeContent = { [self] url, container in
            loads.append(url)
            return make(in: container)
        }
    }
    private func make(in container: NSView) -> QuickLookPreviewContent {
        let view = NSView()
        container.addSubview(view)
        return QuickLookPreviewContent(view: view) { [self] in closes += 1 }
    }
}

@MainActor
private final class SelectionContext {
    let fixture: DetailsWidthFixture
    let access = SelectionPanelAccess()
    let preview = SelectionPreview()
    var owner: ExplorerWindow?
    var galleries: [FileGalleryPreview] = []
    var galleryProbes: [SelectionPreview] = []
    var tasks: [Task<Void, Never>] = []
    var queries: [Task<TagMetadataQuery.Result, any Error>] = []
    var queryOwners: [TagMetadataQuery] = []
    var retiredPanes: [CompanionPane] = []
    var controlledSource: ControlledWidthListing?

    init() throws { fixture = try DetailsWidthFixture() }

    func prepare(mode: FileBrowser.ViewMode, source: ControlledWidthListing? = nil) async throws -> (ExplorerWindow, CompanionPane) {
        controlledSource = source
        fixture.defaults.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
        let empty: DirectoryReadOperation = { _, _, receive in
            await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
        }
        let read = source?.operation ?? empty
        let window = fixture.window(commitFactory: {
            GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
        }, readDirectory: read, quickLookPanelAccess: access.access, gitReader: { _ in nil })
        owner = window
        preview.install(window.filePreview)
        window.browser.setAutomaticallyFitsDetailsColumns(false)
        window.navigate(try fixture.folder("Primary"))
        if let source { await deliverInitial(source) }
        await window.listingTask?.value
        await window.gitTask?.value
        window.openCompanion(.folder(try fixture.folder("Companion")), readDirectory: read)
        let pane = try #require(window.companion)
        pane.address.readFolders = { _, _ in [] }
        pane.browser.setAutomaticallyFitsDetailsColumns(false)
        if let source { await deliverInitial(source) }
        await pane.task?.value
        await pane.gitTask?.value
        for browser in [window.browser, pane.browser] {
            // Expose the empty gallery before any cached entry can reach its native defaults.
            browser.viewMode = .gallery
            let gallery = try #require(selectionDescendants(browser.view).compactMap { $0 as? FileGalleryPreview }.first)
            galleries.append(gallery)
            let probe = SelectionPreview()
            galleryProbes.append(probe)
            probe.install(gallery)
            browser.viewMode = mode
        }
        return (window, pane)
    }

    func cleanup() async {
        if let owner {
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
                search.stop()
            }
            owner.cancelTagPreparation()
            owner.filePreview.closePresentation()
            owner.filePreview.clearPreview()
        }
        for gallery in galleries { gallery.clearPreview() }
        controlledSource?.cancelAll()
        for query in queryOwners { query.cancel() }
        for query in queries { query.cancel() }
        for task in tasks { task.cancel() }
        for query in queries { _ = await query.result }
        for task in tasks { await task.value }
        for pane in retiredPanes {
            await pane.drainGitStatus()
            await pane.browser.gitCommitDetails.shutdown()
        }
        await fixture.cleanup()
        access.panel.releaseReferences()
    }
}

@MainActor
private extension SelectionContext {
    func deliverInitial(_ source: ControlledWidthListing) async {
        let request = await source.next()
        await request.deliver([selectionEntry("A.txt", in: request.url), selectionEntry("B.txt", in: request.url)], finished: true)
        request.finish()
    }

    func retainWork() {
        guard let owner else { return }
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

private func selectionEntry(_ name: String, in folder: URL) -> FileEntry {
    let url = folder.appendingPathComponent(name)
    return FileEntry(url: url, id: url.path, name: name, isDirectory: false, isPackage: false,
        isSymbolicLink: false, isPlaceholder: false, size: 12, modified: .distantPast,
        created: .distantPast, kind: "Cached fixture", typeIdentifier: "public.data", tags: [])
}

@MainActor
private final class SelectionForeignDataSource: NSObject, @preconcurrency QLPreviewPanelDataSource {
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { 0 }
    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! { nil }
}

@MainActor
private final class SelectionResponderWindow: NSWindow {
    var responderForSelection: NSResponder?
    override var firstResponder: NSResponder? { responderForSelection }
}

@MainActor
private struct SelectionSetup {
    let context: SelectionContext
    let owner: ExplorerWindow
    let pane: CompanionPane
    let primary: [FileEntry]
    let companion: [FileEntry]
    let secondary: Bool
    let source: ControlledWidthListing?
    var target: FileBrowser { secondary ? pane.browser : owner.browser }
    var entries: [FileEntry] { secondary ? companion : primary }
    var privateURLs: [URL] {
        (0..<owner.numberOfPreviewItems(in: nil)).compactMap {
            owner.previewPanel(nil, previewItemAt: $0)?.previewItemURL
        }
    }
    func activate(_ secondary: Bool) throws {
        if secondary {
            let activate = try #require(pane.activate)
            activate()
        } else {
            let field = try #require(owner.search.searchField as? PaneSearchField)
            let activate = try #require(field.activate)
            activate()
        }
    }
    func publish() throws {
        let panel = context.access.panel
        panel.currentController = owner
        panel.isVisible = true
        let urls = owner.commandSelection.map(\.url)
        owner.quickLook(nil)
        try #require(context.access.creates == 1 && panel.reloads == 1)
        try #require(panel.publications == [urls] && privateURLs == urls)
        try #require(panel.writesAndOrders == [1, 1, 1, 0])
    }
}

@MainActor
private func withSelectionSetup(secondary: Bool, controlled: Bool = false,
    _ body: @MainActor (SelectionSetup) async throws -> Void) async throws {
    let c = try SelectionContext()
    do {
        let source = controlled ? c.fixture.listing() : nil
        let (owner, pane) = try await c.prepare(mode: .details, source: source)
        let primaryFolder = try #require(owner.browser.acceptedColumnFolder)
        let companionFolder = try #require(pane.browser.acceptedColumnFolder)
        let primary = [selectionEntry("A.txt", in: primaryFolder), selectionEntry("B.txt", in: primaryFolder)]
        let companion = [selectionEntry("A.txt", in: companionFolder), selectionEntry("B.txt", in: companionFolder)]
        if !controlled {
            owner.browser.display(primary, directory: primaryFolder)
            pane.browser.display(companion, directory: companionFolder)
        }
        owner.browser.select(urls: [primary[0].url])
        pane.browser.select(urls: [companion[0].url])
        let setup = SelectionSetup(context: c, owner: owner, pane: pane, primary: primary,
            companion: companion, secondary: secondary, source: source)
        try setup.activate(secondary)
        try #require(owner.commandBrowser === setup.target && owner.commandSelection == [setup.entries[0]])
        try #require(c.access.creates == 0 && setup.privateURLs.isEmpty)
        try await body(setup)
    } catch {
        await c.cleanup()
        throw error
    }
    await c.cleanup()
}

extension AppKitWindowTests {
@Suite @MainActor
struct QuickLookSelectionTests {
    @Test(arguments: [false, true], FileBrowser.ViewMode.allCases)
    func visibleOwnedSingleSessionFollowsInstalledSelection(_ secondary: Bool, _ mode: FileBrowser.ViewMode) async throws {
        let c = try SelectionContext()
        do {
            let (owner, pane) = try await c.prepare(mode: mode)
            let primaryFolder = try #require(owner.browser.acceptedColumnFolder)
            let companionFolder = try #require(pane.browser.acceptedColumnFolder)
            let primary = [selectionEntry("A.txt", in: primaryFolder), selectionEntry("B.txt", in: primaryFolder)]
            let companion = [selectionEntry("A.txt", in: companionFolder), selectionEntry("B.txt", in: companionFolder)]
            owner.browser.display(primary, directory: primaryFolder)
            pane.browser.display(companion, directory: companionFolder)
            owner.browser.select(urls: [primary[0].url])
            pane.browser.select(urls: [companion[0].url])
            let search = try #require(owner.search.searchField as? PaneSearchField)
            try #require(search.activate != nil && pane.activate != nil)
            if secondary { pane.activate?() } else { search.activate?() }
            let target = secondary ? pane.browser : owner.browser
            let entries = secondary ? companion : primary
            let previewItem = try #require(owner.splits.splitViewItems.first { $0.viewController === owner.filePreview })
            try #require(previewItem.isCollapsed)
            try #require(owner.commandBrowser === target && owner.commandSelection == [entries[0]])
            try #require(owner.secondaryIsActive == secondary && !owner.isClosed && owner.fileCommandsAllowed)
            try #require(c.access.creates == 0 && c.access.panel.publications.isEmpty)
            if mode == .gallery {
                try #require(c.galleryProbes[0].loads.last == primary[0].url)
                try #require(c.galleryProbes[1].loads.last == companion[0].url)
            }
            let histories = [owner.history, pane.history]
            let options = [owner.options, pane.options]
            let identities = [owner.navigationIdentity, pane.navigationIdentity]
            let folders = [owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder]
            let panel = c.access.panel
            // Authority and visibility are independent logical inputs, never native callbacks.
            panel.currentController = owner
            panel.isVisible = true
            owner.quickLook(nil)
            try #require(c.access.creates == 1 && panel.reloads == 1 && panel.shows == 1)
            try #require(panel.writesAndOrders == [1, 1, 1, 0])
            try #require(panel.dataSource === owner && panel.delegate === owner)
            try #require(panel.publications == [[entries[0].url]])
            try #require(owner.numberOfPreviewItems(in: nil) == 1)
            try #require(owner.previewPanel(nil, previewItemAt: 0)?.previewItemURL == entries[0].url)
            let writesAndOrders = panel.writesAndOrders
            let inactiveGallery = c.galleryProbes[secondary ? 0 : 1]
            let inactiveReads = inactiveGallery.reads
            let inactiveLoads = inactiveGallery.loads
            let inactiveIcons = inactiveGallery.icons

            target.select(urls: [entries[1].url])

            // Intended missing-follow regression; actual red is manager-owned and UNRUN here.
            #expect(panel.published == [entries[1].url])
            #expect(owner.previewPanel(nil, previewItemAt: 0)?.previewItemURL == entries[1].url)
            #expect(panel.reloads == 2)
            #expect(panel.publications == [[entries[0].url], [entries[1].url]])
            #expect(owner.numberOfPreviewItems(in: nil) == 1)
            #expect(c.access.creates == 1 && panel.writesAndOrders == writesAndOrders)
            #expect(panel.isVisible && panel.currentController as AnyObject? === owner)
            #expect(panel.dataSource === owner && panel.delegate === owner)
            #expect(owner.commandBrowser === target && owner.commandSelection == [entries[1]])
            #expect(owner.inspector.entries == [entries[1]] && owner.secondaryIsActive == secondary)
            #expect(owner.browser.selected == [primary[secondary ? 0 : 1]])
            #expect(pane.browser.selected == [companion[secondary ? 1 : 0]])
            #expect(owner.browser.entries == primary && pane.browser.entries == companion)
            #expect(owner.browser.viewMode == mode && pane.browser.viewMode == mode)
            #expect([owner.history, pane.history] == histories && [owner.options, pane.options] == options)
            #expect([owner.navigationIdentity, pane.navigationIdentity] == identities)
            #expect([owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder] == folders)
            #expect(owner.commandRoute == .folder(secondary ? companionFolder : primaryFolder))
            #expect(!owner.isClosed && owner.fileCommandsAllowed && previewItem.isCollapsed)
            #expect(c.preview.reads.isEmpty && c.preview.loads.isEmpty && !owner.filePreview.dateClockIsRunning)
            #expect(inactiveGallery.reads == inactiveReads && inactiveGallery.loads == inactiveLoads && inactiveGallery.icons == inactiveIcons)
            if mode == .gallery {
                let gallery = c.galleryProbes[secondary ? 1 : 0]
                #expect(gallery.reads.last == entries[1].url && gallery.loads.last == entries[1].url)
                #expect(gallery.icons.last == entries[1].url.path)
            }
        } catch {
            await c.cleanup()
            throw error
        }
        await c.cleanup()
    }
}
}

extension AppKitWindowTests.QuickLookSelectionTests {
    @Test(arguments: [false, true], ["active", "metadata", "inactive", "closed", "scoped", "stopped", "replaced"])
    func acceptedRefreshFollowsOnlyActiveNewURLAndLateCallbacksStayInert(_ secondary: Bool, _ scenario: String) async throws {
        let refresh = ["active", "metadata", "inactive"].contains(scenario)
        try await withSelectionSetup(secondary: secondary, controlled: refresh) { s in
            let c = s.context, owner = s.owner, pane = s.pane, panel = c.access.panel
            try s.publish()
            let initial = s.privateURLs
            let writesAndOrders = panel.writesAndOrders
            let histories = [owner.history, pane.history]
            let options = [owner.options, pane.options]
            if refresh {
                let source = try #require(s.source)
                let refreshSecondary = scenario == "inactive" ? !secondary : secondary
                let browser = refreshSecondary ? pane.browser : owner.browser
                let entries = refreshSecondary ? s.companion : s.primary
                let old = entries[0]
                let url = scenario == "metadata" ? old.url : entries[1].url
                // A stable cached identity can acquire a new URL in an accepted snapshot.
                let replacement = FileEntry(url: url, id: old.id, name: url.lastPathComponent,
                    isDirectory: false, isPackage: false, isSymbolicLink: false, isPlaceholder: false,
                    size: 13, modified: old.modified, created: old.created, kind: old.kind,
                    typeIdentifier: old.typeIdentifier, tags: old.tags)
                if refreshSecondary { pane.refresh() } else { owner.refresh(nil) }
                let request = await source.next()
                await request.deliver([entries[1]])
                #expect(browser.selected == [old])
                #expect(s.privateURLs == initial && panel.publications == [initial] && panel.reloads == 1)
                await request.deliver([replacement], finished: true)
                request.finish()
                await (refreshSecondary ? pane.task : owner.listingTask)?.value
                #expect(browser.selected == [replacement])
                let expected = scenario == "active" ? [url] : initial
                #expect(s.privateURLs == expected && panel.published == expected)
                #expect(panel.publications == (scenario == "active" ? [initial, expected] : [initial]))
                #expect(panel.reloads == (scenario == "active" ? 2 : 1))
                #expect(panel.writesAndOrders == writesAndOrders && c.access.creates == 1)
                #expect(owner.secondaryIsActive == secondary && owner.commandBrowser === s.target)
                #expect([owner.history, pane.history] == histories && [owner.options, pane.options] == options)
            } else {
                let callbackBrowser = ["stopped", "replaced"].contains(scenario) ? pane.browser : s.target
                let callback = try #require(callbackBrowser.selectionChanged)
                let paneCallback = try #require(pane.selectionChanged)
                c.retainWork()
                switch scenario {
                case "closed":
                    try #require(c.fixture.application.ejecting.isEmpty && !c.fixture.application.isOperating)
                    try #require(c.fixture.application.applicationShouldTerminate(NSApp) == .terminateNow)
                    owner.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: owner.window))
                    try #require(owner.isClosed)
                case "scoped":
                    let scope = try ScopedTagLocation(tag: "Fixture", roots: [s.entries[0].url.deletingLastPathComponent()])
                    if secondary { pane.navigate(.scopedTag(scope)) } else { owner.navigate(.scopedTag(scope)) }
                    try #require(owner.commandRoute == .scopedTag(scope))
                case "stopped": pane.stop()
                default:
                    c.retiredPanes.append(pane)
                    let empty: DirectoryReadOperation = { _, _, receive in
                        await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
                    }
                    owner.openCompanion(.folder(try c.fixture.folder("Replacement")), readDirectory: empty)
                    let replacement = try #require(owner.companion)
                    replacement.address.readFolders = { _, _ in [] }
                    replacement.browser.setAutomaticallyFitsDetailsColumns(false)
                    await replacement.task?.value
                    await replacement.gitTask?.value
                    try #require(replacement !== pane)
                }
                c.retainWork()
                let retained = s.privateURLs, publications = panel.publications
                let reloads = panel.reloads, creates = c.access.creates
                let orders = panel.writesAndOrders
                let late = [scenario == "stopped" || scenario == "replaced" ? s.companion[1] : s.entries[1]]
                callbackBrowser.select(urls: late.map(\.url))
                callback(late)
                if scenario == "replaced" { paneCallback(late) }
                #expect(s.privateURLs == retained && panel.publications == publications && panel.reloads == reloads)
                #expect(c.access.creates == creates && panel.writesAndOrders == orders)
                if scenario == "closed" || scenario == "scoped" { #expect(retained.isEmpty) }
                else { #expect(retained == initial) }
                #expect(panel.dataSource === owner && panel.delegate === owner)
            }
            #expect(c.preview.reads.isEmpty && c.preview.loads.isEmpty && !owner.filePreview.dateClockIsRunning)
        }
    }

    @Test(arguments: [false, true], ["hidden", "absent", "nilController", "foreignController", "foreignDataSource", "noIntent", "sameURL", "empty", "multiple"])
    func ineligibleSelectionRetainsPrivateIntentAndPanel(_ secondary: Bool, _ guardCase: String) async throws {
        try await withSelectionSetup(secondary: secondary) { s in
            let c = s.context, panel = c.access.panel
            let foreign = SelectionForeignDataSource()
            if guardCase != "noIntent" { try s.publish() }
            else {
                c.access.exists = true
                panel.isVisible = true
                panel.currentController = s.owner
                panel.dataSource = s.owner
                panel.delegate = s.owner
            }
            switch guardCase {
            case "hidden": panel.isVisible = false
            case "absent": c.access.exists = false
            case "nilController": panel.currentController = nil
            case "foreignController": panel.currentController = foreign
            case "foreignDataSource": panel.dataSource = foreign
            default: break
            }
            let urls = s.privateURLs, publications = panel.publications
            let reloads = panel.reloads, creates = c.access.creates
            let writesAndOrders = panel.writesAndOrders
            let controller = panel.currentController as AnyObject?
            let dataSource = panel.dataSource, delegate = panel.delegate
            let history = [s.owner.history, s.pane.history]
            let options = [s.owner.options, s.pane.options]
            let selection: [URL]
            switch guardCase {
            case "sameURL": selection = [s.entries[0].url]
            case "empty": selection = []
            case "multiple": selection = s.entries.map(\.url)
            default: selection = [s.entries[1].url]
            }

            s.target.select(urls: selection)

            #expect(s.privateURLs == urls && panel.publications == publications)
            #expect(panel.reloads == reloads && c.access.creates == creates)
            #expect(panel.writesAndOrders == writesAndOrders)
            #expect(panel.currentController as AnyObject? === controller)
            #expect(panel.dataSource === dataSource && panel.delegate === delegate)
            #expect(s.owner.commandBrowser === s.target && s.owner.secondaryIsActive == secondary)
            #expect(s.owner.commandSelection.map(\.url) == s.entries.filter { selection.contains($0.url) }.map(\.url))
            #expect((secondary ? s.owner.browser : s.pane.browser).selected == [secondary ? s.primary[0] : s.companion[0]])
            #expect([s.owner.history, s.pane.history] == history && [s.owner.options, s.pane.options] == options)
            #expect(c.preview.reads.isEmpty && c.preview.loads.isEmpty)
        }
    }

    @Test(arguments: [false, true], [false, true])
    func capturedBatchStaysOrderedAndSingleIntentResumes(_ secondary: Bool, _ batch: Bool) async throws {
        try await withSelectionSetup(secondary: secondary) { s in
            if batch { s.target.select(urls: s.entries.map(\.url)) }
            let captured = s.owner.commandSelection.map(\.url)
            try #require(captured.count == (batch ? 2 : 1))
            try s.publish()
            let panel = s.context.access.panel
            let writesAndOrders = panel.writesAndOrders
            for selection in [[], s.entries.map(\.url)] as [[URL]] {
                s.target.select(urls: selection)
                #expect(s.privateURLs == captured && panel.publications == [captured] && panel.reloads == 1)
            }
            s.target.select(urls: [s.entries[1].url])
            let afterB = batch ? captured : [s.entries[1].url]
            #expect(s.privateURLs == afterB && panel.published == afterB)
            #expect(panel.publications == (batch ? [captured] : [captured, afterB]))
            s.target.select(urls: [s.entries[0].url])
            #expect(s.privateURLs == captured && panel.published == captured)
            #expect(panel.publications == (batch ? [captured] : [captured, afterB, captured]))
            #expect(panel.reloads == (batch ? 1 : 3))
            #expect(s.context.access.creates == 1 && panel.writesAndOrders == writesAndOrders)
        }
    }

    @Test(arguments: [false, true], ["cached", "selection"])
    func activationPublishesOnlyFinalCommandOwner(_ secondary: Bool, _ delivery: String) async throws {
        try await withSelectionSetup(secondary: !secondary) { s in
            let owner = s.owner, pane = s.pane
            let target = secondary ? pane.browser : owner.browser
            let entries = secondary ? s.companion : s.primary
            if delivery == "cached" { target.select(urls: [entries[1].url]) }
            try s.publish()
            let panel = s.context.access.panel
            let initial = panel.published
            let histories = [owner.history, pane.history]
            let selections = [owner.browser.selected, pane.browser.selected]
            let writesAndOrders = panel.writesAndOrders
            if delivery == "cached" {
                try s.activate(secondary)
                #expect([owner.browser.selected, pane.browser.selected] == selections)
            } else {
                let originalWindow = try #require(owner.window)
                let shell = try #require(originalWindow.contentViewController)
                let window = SelectionResponderWindow(contentRect: originalWindow.contentLayoutRect,
                    styleMask: [.borderless], backing: .buffered, defer: true)
                window.isReleasedWhenClosed = false
                originalWindow.contentViewController = nil
                window.contentViewController = shell
                owner.window = window
                defer {
                    window.responderForSelection = nil
                    window.contentViewController = nil
                    window.contentView = nil
                    owner.window = originalWindow
                    originalWindow.contentViewController = shell
                    window.delegate = nil
                    window.close()
                }
                window.responderForSelection = target.table
                try #require(target.view.window === window)
                target.select(urls: [entries[1].url])
            }
            #expect(owner.secondaryIsActive == secondary && owner.commandBrowser === target)
            #expect(owner.commandSelection == [entries[1]] && owner.inspector.entries == [entries[1]])
            #expect(s.privateURLs == [entries[1].url])
            #expect(panel.publications == [initial, [entries[1].url]] && panel.reloads == 2)
            #expect(s.context.access.creates == 1 && panel.writesAndOrders == writesAndOrders)
            #expect([owner.history, pane.history] == histories)
            #expect((secondary ? owner.browser : pane.browser).selected == [s.entries[0]])
        }
    }
}
