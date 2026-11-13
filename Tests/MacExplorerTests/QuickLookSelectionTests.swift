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

    init() throws { fixture = try DetailsWidthFixture() }

    func prepare(mode: FileBrowser.ViewMode) async throws -> (ExplorerWindow, CompanionPane) {
        fixture.defaults.set(DateTimeFormat.universal.rawValue, forKey: DateTimeFormat.preferenceKey)
        let empty: DirectoryReadOperation = { _, _, receive in
            await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
        }
        let window = fixture.window(commitFactory: {
            GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
        }, readDirectory: empty, quickLookPanelAccess: access.access, gitReader: { _ in nil })
        owner = window
        preview.install(window.filePreview)
        window.browser.setAutomaticallyFitsDetailsColumns(false)
        window.navigate(try fixture.folder("Primary"))
        await window.listingTask?.value
        await window.gitTask?.value
        window.openCompanion(.folder(try fixture.folder("Companion")), readDirectory: empty)
        let pane = try #require(window.companion)
        pane.address.readFolders = { _, _ in [] }
        pane.browser.setAutomaticallyFitsDetailsColumns(false)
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
        for query in queryOwners { query.cancel() }
        for query in queries { query.cancel() }
        for task in tasks { task.cancel() }
        for query in queries { _ = await query.result }
        for task in tasks { await task.value }
        await fixture.cleanup()
        access.panel.releaseReferences()
    }
}

private func selectionEntry(_ name: String, in folder: URL) -> FileEntry {
    let url = folder.appendingPathComponent(name)
    return FileEntry(url: url, id: url.path, name: name, isDirectory: false, isPackage: false,
        isSymbolicLink: false, isPlaceholder: false, size: 12, modified: .distantPast,
        created: .distantPast, kind: "Cached fixture", typeIdentifier: "public.data", tags: [])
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
