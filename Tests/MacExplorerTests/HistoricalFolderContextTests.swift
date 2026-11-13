import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

private actor HistoricalFolderReads {
    private var urls: [URL] = []
    func record(_ url: URL) { urls.append(url.standardizedFileURL) }
    func snapshot() -> [URL] { urls }
}

@MainActor
private final class HistoricalFolderWindow: NSWindow {
    var contextResponder: NSResponder?
    override var firstResponder: NSResponder? { contextResponder }
}

@MainActor
private final class HistoricalFolderFixture {
    let details: DetailsWidthFixture
    let reads = HistoricalFolderReads()
    let owner: ExplorerWindow
    let parents: [URL]
    let currents: [URL]
    let targets: [URL]
    let folders: [[FileEntry]]
    let files: [FileEntry]
    var original: NSWindow?
    var shell: NSViewController?
    var window: HistoricalFolderWindow?
    var galleries: [FileGalleryPreview] = []
    var children: [FileBrowser] = []
    var tasks: [Task<Void, Never>] = []
    var contentCalls = 0
    var sheetCalls = 0

    init(_ details: DetailsWidthFixture) throws {
        self.details = details
        parents = try [details.folder("PrimaryParent"), details.folder("CompanionParent")]
        currents = parents.map { $0.appendingPathComponent("Current", isDirectory: true) }
        targets = parents.map { $0.appendingPathComponent("Target", isDirectory: true) }
        for url in currents + targets {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        }
        folders = zip(currents, targets).map { current, target in
            [current, target].map { url in
                FileEntry(url: url, id: url.path, name: url.lastPathComponent,
                    isDirectory: true, isPackage: false, isSymbolicLink: false, isPlaceholder: false,
                    size: 0, modified: .distantPast, created: .distantPast,
                    kind: "Cached folder", typeIdentifier: "public.folder", tags: [])
            }
        }
        files = try currents.map { folder in
            let url = folder.appendingPathComponent("Retained.txt")
            try Data([65]).write(to: url)
            return FileEntry(url: url, id: url.path, name: url.lastPathComponent,
                isDirectory: false, isPackage: false, isSymbolicLink: false, isPlaceholder: false,
                size: 1, modified: .distantPast, created: .distantPast,
                kind: "Cached file", typeIdentifier: "public.plain-text", tags: [])
        }
        // Set both isolated and process preferences before owner layout restoration.
        details.defaults.set("columns", forKey: "defaultViewMode")
        UserDefaults.standard.set("columns", forKey: "defaultViewMode")
        let reads = self.reads
        let read: DirectoryReadOperation = { url, _, receive in
            await reads.record(url)
            await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
        }
        owner = details.window(commitFactory: {
            GitCommitDetails(reader: { _, _, _ in nil }, debounce: {})
        }, readDirectory: read, quickLookPanelAccess: QuickLookPanelAccess(
            create: { Issue.record("Historical context must not create Quick Look"); return nil },
            existing: { nil }), gitReader: { _ in nil })
        owner.filePreview.availability = { [weak self] _ in self?.contentCalls += 1; return .local }
        owner.filePreview.makeContent = { [weak self] _, container in
            self?.contentCalls += 1
            let view = NSView()
            container.addSubview(view)
            return QuickLookPreviewContent(view: view) {}
        }
        owner.fileCommandSheet = { [weak self] alert, _, _ in
            alert.window.animationBehavior = .none
            self?.sheetCalls += 1
            Issue.record("Context preparation must not present a sheet")
        }
        owner.fileApplicationOpen = { _, _, _ in Issue.record("Unexpected application dispatch") }
        owner.fileApplicationPicker = { _, _, _ in Issue.record("Unexpected application picker") }
        owner.fileApplicationSetDefault = { _, _, _ in Issue.record("Unexpected default application change") }
    }

    func captureTasks() {
        tasks += [owner.listingTask, owner.gitTask, owner.companion?.task, owner.companion?.gitTask,
            details.application.operationTask].compactMap { $0 }
        tasks += Array(owner.address.folderTasks.values)
        if let pane = owner.companion { tasks += Array(pane.address.folderTasks.values) }
        for browser in [owner.browser] + (owner.companion.map { [$0.browser] } ?? []) + children {
            tasks += [browser.detailsFitTask, browser.automaticDetailsFitTask].compactMap { $0 }
        }
    }

    func settle() async {
        captureTasks()
        await owner.listingTask?.value
        await owner.companion?.task?.value
        await owner.gitTask?.value
        await owner.companion?.gitTask?.value
        captureTasks()
    }

    func prepareBrowser(_ browser: FileBrowser) throws {
        try #require(browser.entries.isEmpty && browser.selected.isEmpty)
        browser.setAutomaticallyFitsDetailsColumns(false)
        browser.viewMode = .gallery
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { views($0) } }
        let gallery = try #require(views(browser.view).compactMap { $0 as? FileGalleryPreview }.first)
        gallery.availability = { [weak self] _ in self?.contentCalls += 1; return .local }
        gallery.makeContent = { [weak self] _, container in
            self?.contentCalls += 1
            let view = NSView()
            container.addSubview(view)
            return QuickLookPreviewContent(view: view) {}
        }
        gallery.iconForFile = { [weak self] _ in self?.contentCalls += 1; return nil }
        galleries.append(gallery)
        browser.viewMode = .columns
    }

    func prepare() async throws {
        owner.navigate(parents[0])
        await settle()
        let reads = self.reads
        let read: DirectoryReadOperation = { url, _, receive in
            await reads.record(url)
            await receive(DirectorySnapshot(entries: [], finished: true, skipped: 0))
        }
        owner.openCompanion(.folder(parents[1]), readDirectory: read)
        let pane = try #require(owner.companion)
        pane.address.readFolders = { _, _ in [] }
        await settle()
        try prepareBrowser(owner.browser)
        try prepareBrowser(pane.browser)
        original = try #require(owner.window)
        shell = try #require(original?.contentViewController)
        let window = HistoricalFolderWindow(contentRect: NSRect(x: 0, y: 0, width: 1800, height: 900),
            styleMask: [.borderless], backing: .buffered, defer: true)
        self.window = window
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        original?.animationBehavior = .none
        original?.contentViewController = nil
        window.contentViewController = shell
        owner.window = window
        window.orderFront(nil)
        try #require(window.isVisible && window.windowController === owner)
        try #require(owner.browser.view.window === window && pane.browser.view.window === window)
        try #require(owner.splits.splitViewItems.first { $0.viewController === owner.filePreview }?.isCollapsed == true)
    }

    func navigate(_ url: URL, secondary: Bool) async throws {
        if secondary {
            let pane = try #require(owner.companion)
            pane.navigate(url)
        }
        else { owner.navigate(url) }
        await settle()
    }

    func installHistory(secondary: Bool, alreadySelectedTarget: Bool) async throws -> FileBrowser {
        let index = secondary ? 1 : 0
        let pane = try #require(owner.companion)
        let root = secondary ? pane.browser : owner.browser
        await settle()
        try await navigate(parents[index], secondary: secondary)
        try #require(root.viewMode == .columns)
        root.display(folders[index], directory: parents[index])
        root.select(urls: [alreadySelectedTarget ? targets[index] : currents[index]])
        // display(Current) copies this selection before installing the child's callback.
        try await navigate(currents[index], secondary: secondary)
        root.display([files[index]], directory: currents[index])
        root.select(urls: [files[index].url])
        let child = try #require(root.children.compactMap { $0 as? FileBrowser }.first {
            $0.acceptedColumnFolder == parents[index].standardizedFileURL
                || $0.entries == folders[index]
        })
        children.append(child)
        try #require(root.children.contains { $0 === child } && child.parent === root)
        try #require(child !== root && child.viewMode == .list && child.entries == folders[index])
        try #require(child.view.isDescendant(of: root.view) && child.view.window === window)
        try #require(!child.view.isHiddenOrHasHiddenAncestor && child.collection.window === window)
        try #require(child.selected.map(\.url) == [alreadySelectedTarget ? targets[index] : currents[index]])
        try #require(child.collection.delegate === child && child.collection.dataSource === child)
        try #require(child.collection.menu?.delegate === child && child.collection.prepareContext != nil)
        try #require(child.selectionChanged != nil && child.open != nil)
        try #require(root.acceptedColumnFolder == currents[index].standardizedFileURL)
        try #require(root.selected == [files[index]])
        captureTasks()
        return child
    }

    func cleanup() async {
        captureTasks()
        owner.cancelTagPreparation()
        await owner.drainTagPreparation()
        var queries: [Task<TagMetadataQuery.Result, any Error>] = []
        var queryOwners: [TagMetadataQuery] = []
        for search in [owner.scopedTagSearch] + (owner.companion.map { [$0.scopedTagSearch] } ?? []) {
            details.track(search)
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
        for browser in [owner.browser] + (owner.companion.map { [$0.browser] } ?? []) + children {
            browser.suspendFolderSurface()
        }
        for query in queryOwners { query.cancel() }
        for query in queries { query.cancel() }
        for task in tasks { task.cancel() }
        owner.filePreview.closePresentation()
        owner.filePreview.clearPreview()
        for gallery in galleries { gallery.clearPreview() }
        for query in queries { _ = await query.result }
        for task in tasks { await task.value }
        await owner.companion?.drainGitStatus()
        for browser in [owner.browser] + (owner.companion.map { [$0.browser] } ?? []) + children {
            await browser.gitCommitDetails.shutdown()
        }
        if let window {
            window.contextResponder = nil
            window.contentViewController = nil
            window.contentView = nil
            owner.window = original
            original?.contentViewController = shell
            window.delegate = nil
            window.animationBehavior = .none
            window.orderOut(nil)
            window.close()
        }
    }
}

extension AppKitWindowTests {
@MainActor
struct HistoricalFolderContextTests {
    // Draft 100: an installed selection-owner control, not physical-click or Windows parity proof.
    @Test(arguments: [false, true], [false, true])
    func historicalFolderContextRetainsCurrentRoute(_ secondary: Bool, alreadySelectedTarget: Bool) async throws {
        try #require(ProcessInfo.processInfo.environment["MAC_EXPLORER_APPKIT_TEST_HOST"] == "1")
        try await withDetailsWidthFixture { details in
            let c = try HistoricalFolderFixture(details)
            do {
                try await c.prepare()
                let owner = c.owner
                let pane = try #require(owner.companion)
                let index = secondary ? 1 : 0
                let root = secondary ? pane.browser : owner.browser
                let other = secondary ? owner.browser : pane.browser
                _ = try await c.installHistory(secondary: !secondary, alreadySelectedTarget: false)
                // Positive control uses the real installed child callback, with its own read delta.
                let control = try await c.installHistory(secondary: secondary, alreadySelectedTarget: alreadySelectedTarget)
                let controlReads = await c.reads.snapshot()
                let controlIdentity = secondary ? pane.navigationIdentity : owner.navigationIdentity
                control.select(urls: [c.targets[index]])
                await c.settle()
                let controlAfter = await c.reads.snapshot()
                try #require(Array(controlAfter.dropFirst(controlReads.count)) == [c.targets[index].standardizedFileURL])
                try #require((secondary ? pane.navigationIdentity : owner.navigationIdentity) != controlIdentity)
                try #require((secondary ? pane.route : owner.history.location) == .folder(c.targets[index].standardizedFileURL))
                try #require(root.acceptedColumnFolder == c.targets[index].standardizedFileURL)

                let child = try await c.installHistory(secondary: secondary, alreadySelectedTarget: alreadySelectedTarget)
                let window = try #require(c.window)
                let primarySearch = try #require(owner.search.searchField as? PaneSearchField)
                let activatePrimary = try #require(primarySearch.activate)
                let activateCompanion = try #require(pane.activate)
                if secondary { activatePrimary() } else { activateCompanion() }
                try #require(owner.commandBrowser === other && owner.secondaryIsActive != secondary)
                window.contextResponder = child.collection
                try #require(window.firstResponder === child.collection)
                try #require(child.iconGrouping == .none && child.numberOfSections(in: child.collection) == 1)
                let targetRow = try #require(child.entries.firstIndex { $0.url == c.targets[index] })
                let targetIndex = IndexPath(item: targetRow, section: 0)
                try #require(child.collectionView(child.collection, numberOfItemsInSection: 0) == child.entries.count)
                try #require(child.collection.selectionIndexPaths.contains(targetIndex) == alreadySelectedTarget)
                let menu = try #require(child.collection.menu)
                let histories = [owner.history, pane.history]
                let options = [owner.options, pane.options]
                let identities = [owner.navigationIdentity, pane.navigationIdentity]
                let routes = [owner.history.location, pane.route]
                let accepted = [owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder]
                try #require(routes == c.currents.map { .folder($0.standardizedFileURL) })
                try #require(accepted == c.currents.map { $0.standardizedFileURL })
                let otherSelection = other.selected
                let rootChildren = root.children.compactMap { $0 as? FileBrowser }.map(ObjectIdentifier.init)
                let otherChildren = other.children.compactMap { $0 as? FileBrowser }.map(ObjectIdentifier.init)
                let contents = try c.files.map { try Data(contentsOf: $0.url) }
                let calls = c.contentCalls
                let reads = await c.reads.snapshot()
                try #require(!details.application.isOperating && details.application.operationTask == nil)
                try #require(details.application.undoStack.isEmpty && details.application.ejecting.isEmpty)
                try #require(root.viewMode == .columns && other.viewMode == .columns)
                c.captureTasks()

                child.collection.prepareContext?(targetIndex)
                // Observe immediate navigation identity before asynchronous acceptance can hide it.
                #expect([owner.navigationIdentity, pane.navigationIdentity] == identities)
                menu.delegate?.menuNeedsUpdate?(menu)
                menu.update()
                c.captureTasks()
                #expect(!menu.items.isEmpty)
                #expect(menu.items.contains {
                    $0.action == #selector(ExplorerWindow.renameItem(_:)) && $0.target === owner && $0.isEnabled
                })
                #expect(owner.commandBrowser === root && owner.secondaryIsActive == secondary)
                #expect(owner.commandSelection == [c.folders[index][1]])
                #expect(owner.inspector.entries == [c.folders[index][1]])
                #expect(owner.commandRoute == .folder(c.currents[index].standardizedFileURL))
                await c.settle()
                let afterReads = await c.reads.snapshot()
                // Intended red outcomes stay nonfatal so both trigger stages and owned tasks drain.
                #expect(afterReads == reads, "Context preparation must not invoke another directory read")
                #expect([owner.navigationIdentity, pane.navigationIdentity] == identities)
                #expect([owner.history, pane.history] == histories)
                #expect([owner.history.location, pane.route] == routes)
                #expect([owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder] == accepted)
                #expect(root.children.compactMap { $0 as? FileBrowser }.map(ObjectIdentifier.init) == rootChildren)
                #expect(child.parent === root && child.view.window === window)
                #expect(root.entries == [c.files[index]])
                #expect(root.selected == [c.folders[index][1]] && child.selected == [c.folders[index][1]])
                #expect(owner.commandSelection == [c.folders[index][1]] && owner.inspector.entries == [c.folders[index][1]])
                let otherIndex = secondary ? 0 : 1
                try #require([owner.history, pane.history][otherIndex] == histories[otherIndex])
                try #require([owner.navigationIdentity, pane.navigationIdentity][otherIndex] == identities[otherIndex])
                try #require([owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder][otherIndex] == accepted[otherIndex])
                try #require((secondary ? owner.history.location : pane.route) == routes[otherIndex])
                try #require(other.selected == otherSelection)
                try #require(other.children.compactMap { $0 as? FileBrowser }.map(ObjectIdentifier.init) == otherChildren)
                try #require([owner.options, pane.options] == options)
                try #require(root.viewMode == .columns && other.viewMode == .columns)
                try #require(c.contentCalls == calls && c.sheetCalls == 0 && window.sheets.isEmpty)
                try #require(!details.application.isOperating && details.application.operationTask == nil)
                try #require(details.application.undoStack.isEmpty && details.application.ejecting.isEmpty)
                try #require(try c.files.map { try Data(contentsOf: $0.url) } == contents)
            } catch {
                await c.cleanup()
                throw error
            }
            await c.cleanup()
        }
    }
}
}

extension AppKitWindowTests.HistoricalFolderContextTests {
    @Test(arguments: [false, true])
    func ordinaryHistoricalSelectionNavigatesAfterContext(_ secondary: Bool) async throws {
        try #require(ProcessInfo.processInfo.environment["MAC_EXPLORER_APPKIT_TEST_HOST"] == "1")
        try await withDetailsWidthFixture { details in
            let c = try HistoricalFolderFixture(details)
            do {
                try await c.prepare()
                let owner = c.owner
                let pane = try #require(owner.companion)
                let index = secondary ? 1 : 0
                let otherIndex = secondary ? 0 : 1
                let root = secondary ? pane.browser : owner.browser
                let other = secondary ? owner.browser : pane.browser
                _ = try await c.installHistory(secondary: !secondary, alreadySelectedTarget: false)
                let primarySearch = try #require(owner.search.searchField as? PaneSearchField)
                let activatePrimary = try #require(primarySearch.activate)
                let activateCompanion = try #require(pane.activate)
                let window = try #require(c.window)
                let contents = try c.files.map { try Data(contentsOf: $0.url) }
                let calls = c.contentCalls

                for requestCount in [1, 3] {
                    let child = try await c.installHistory(secondary: secondary, alreadySelectedTarget: false)
                    if secondary { activatePrimary() } else { activateCompanion() }
                    try #require(owner.commandBrowser === other)
                    window.contextResponder = child.collection
                    let row = try #require(child.entries.firstIndex { $0.url == c.targets[index] })
                    let path = IndexPath(item: row, section: 0)
                    try #require(child.iconGrouping == .none && child.numberOfSections(in: child.collection) == 1)
                    try #require(!child.collection.selectionIndexPaths.contains(path))
                    let menu = try #require(child.collection.menu)
                    let histories = [owner.history, pane.history]
                    let identities = [owner.navigationIdentity, pane.navigationIdentity]
                    let routes = [owner.history.location, pane.route]
                    let accepted = [owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder]
                    let options = [owner.options, pane.options]
                    let otherSelection = other.selected
                    let rootChildren = root.children.compactMap { $0 as? FileBrowser }.map(ObjectIdentifier.init)
                    let otherChildren = other.children.compactMap { $0 as? FileBrowser }.map(ObjectIdentifier.init)
                    let reads = await c.reads.snapshot()
                    try #require(routes == c.currents.map { .folder($0.standardizedFileURL) })
                    try #require(accepted == c.currents.map { $0.standardizedFileURL })

                    for _ in 0..<requestCount {
                        c.captureTasks()
                        child.collection.prepareContext?(path)
                        menu.delegate?.menuNeedsUpdate?(menu)
                        menu.update()
                        c.captureTasks()
                        await c.settle()
                        let contextReads = await c.reads.snapshot()
                        #expect(contextReads == reads)
                        #expect([owner.navigationIdentity, pane.navigationIdentity] == identities)
                        #expect([owner.history, pane.history] == histories)
                        #expect([owner.history.location, pane.route] == routes)
                        #expect([owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder] == accepted)
                        #expect(root.children.compactMap { $0 as? FileBrowser }.map(ObjectIdentifier.init) == rootChildren)
                        #expect(root.entries == [c.files[index]])
                        #expect(child.selected == [c.folders[index][1]] && root.selected == child.selected)
                        #expect(owner.commandBrowser === root && owner.secondaryIsActive == secondary)
                        #expect(owner.commandSelection == child.selected && owner.inspector.entries == child.selected)
                        #expect(owner.commandRoute == .folder(c.currents[index].standardizedFileURL))
                        #expect(menu.items.contains {
                            $0.action == #selector(ExplorerWindow.renameItem(_:)) && $0.target === owner && $0.isEnabled
                        })
                        try #require([owner.history, pane.history][otherIndex] == histories[otherIndex])
                        try #require([owner.navigationIdentity, pane.navigationIdentity][otherIndex] == identities[otherIndex])
                        try #require([owner.history.location, pane.route][otherIndex] == routes[otherIndex])
                        try #require([owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder][otherIndex] == accepted[otherIndex])
                        try #require(other.selected == otherSelection)
                        try #require(other.children.compactMap { $0 as? FileBrowser }.map(ObjectIdentifier.init) == otherChildren)
                        try #require([owner.options, pane.options] == options)
                    }

                    try #require(child.parent === root && child.view.window === window)
                    try #require(root.children.contains { $0 === child })
                    let ordinaryReads = await c.reads.snapshot()
                    let ordinaryIdentity = secondary ? pane.navigationIdentity : owner.navigationIdentity
                    // The installed ordinary callback must run after every context scope has returned.
                    c.captureTasks()
                    child.select(urls: [c.targets[index]])
                    c.captureTasks()
                    await c.settle()
                    let afterReads = await c.reads.snapshot()
                    #expect(Array(afterReads.dropFirst(ordinaryReads.count)) == [c.targets[index].standardizedFileURL])
                    #expect((secondary ? pane.navigationIdentity : owner.navigationIdentity) != ordinaryIdentity)
                    #expect((secondary ? pane.route : owner.history.location) == .folder(c.targets[index].standardizedFileURL))
                    #expect((secondary ? pane.history : owner.history) != histories[index])
                    #expect(root.acceptedColumnFolder == c.targets[index].standardizedFileURL)
                    try #require([owner.history, pane.history][otherIndex] == histories[otherIndex])
                    try #require([owner.navigationIdentity, pane.navigationIdentity][otherIndex] == identities[otherIndex])
                    try #require([owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder][otherIndex] == accepted[otherIndex])
                    try #require([owner.history.location, pane.route][otherIndex] == routes[otherIndex])
                    try #require(other.selected == otherSelection)
                    try #require(other.children.compactMap { $0 as? FileBrowser }.map(ObjectIdentifier.init) == otherChildren)
                    try #require([owner.options, pane.options] == options)
                    try #require(root.viewMode == .columns && other.viewMode == .columns)
                    try #require(c.contentCalls == calls && c.sheetCalls == 0 && window.sheets.isEmpty)
                    try #require(!details.application.isOperating && details.application.operationTask == nil)
                    try #require(details.application.undoStack.isEmpty && details.application.ejecting.isEmpty)
                    try #require(try c.files.map { try Data(contentsOf: $0.url) } == contents)
                }
            } catch {
                await c.cleanup()
                throw error
            }
            await c.cleanup()
        }
    }

    @Test(arguments: [false, true])
    func blankAndMultipleHistoricalContextRetainCurrentRoute(_ secondary: Bool) async throws {
        try #require(ProcessInfo.processInfo.environment["MAC_EXPLORER_APPKIT_TEST_HOST"] == "1")
        try await withDetailsWidthFixture { details in
            let c = try HistoricalFolderFixture(details)
            do {
                try await c.prepare()
                let owner = c.owner
                let pane = try #require(owner.companion)
                let index = secondary ? 1 : 0
                let otherIndex = secondary ? 0 : 1
                let root = secondary ? pane.browser : owner.browser
                let other = secondary ? owner.browser : pane.browser
                _ = try await c.installHistory(secondary: !secondary, alreadySelectedTarget: false)
                let child = try await c.installHistory(secondary: secondary, alreadySelectedTarget: false)
                let window = try #require(c.window)
                window.contextResponder = child.collection
                let primarySearch = try #require(owner.search.searchField as? PaneSearchField)
                let activatePrimary = try #require(primarySearch.activate)
                let activateCompanion = try #require(pane.activate)
                let histories = [owner.history, pane.history]
                let identities = [owner.navigationIdentity, pane.navigationIdentity]
                let routes = [owner.history.location, pane.route]
                let accepted = [owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder]
                let options = [owner.options, pane.options]
                let otherSelection = other.selected
                let rootChildren = root.children.compactMap { $0 as? FileBrowser }.map(ObjectIdentifier.init)
                let otherChildren = other.children.compactMap { $0 as? FileBrowser }.map(ObjectIdentifier.init)
                let contents = try c.files.map { try Data(contentsOf: $0.url) }
                let calls = c.contentCalls
                let reads = await c.reads.snapshot()
                try #require(routes == c.currents.map { .folder($0.standardizedFileURL) })
                try #require(accepted == c.currents.map { $0.standardizedFileURL })
                // Two folders project a cached multi-selection without the one-folder open path.
                child.select(urls: c.folders[index].map(\.url))
                await c.settle()
                try #require(child.selected == c.folders[index] && root.selected == child.selected)
                try #require(child.collection.selectionIndexPaths.count == 2)
                try #require(child.iconGrouping == .none && child.numberOfSections(in: child.collection) == 1)
                let row = try #require(child.entries.firstIndex { $0.url == c.targets[index] })
                let path = IndexPath(item: row, section: 0)
                let menu = try #require(child.collection.menu)

                let contextPaths: [IndexPath?] = [path, path, nil, nil]
                for contextPath in contextPaths {
                    if secondary { activatePrimary() } else { activateCompanion() }
                    try #require(owner.commandBrowser === other)
                    let expected = contextPath == nil ? [] : c.folders[index]
                    c.captureTasks()
                    child.collection.prepareContext?(contextPath)
                    menu.delegate?.menuNeedsUpdate?(menu)
                    menu.update()
                    c.captureTasks()
                    await c.settle()
                    let afterReads = await c.reads.snapshot()
                    #expect(afterReads == reads)
                    #expect([owner.navigationIdentity, pane.navigationIdentity] == identities)
                    #expect([owner.history, pane.history] == histories)
                    #expect([owner.history.location, pane.route] == routes)
                    #expect([owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder] == accepted)
                    #expect(root.children.compactMap { $0 as? FileBrowser }.map(ObjectIdentifier.init) == rootChildren)
                    #expect(child.parent === root && child.view.window === window)
                    #expect(root.entries == [c.files[index]])
                    #expect(child.selected == expected && root.selected == expected)
                    #expect(child.collection.selectionIndexPaths.count == expected.count)
                    #expect(owner.commandBrowser === root && owner.secondaryIsActive == secondary)
                    #expect(owner.commandSelection == expected && owner.inspector.entries == expected)
                    #expect(owner.commandRoute == .folder(c.currents[index].standardizedFileURL))
                    #expect(!menu.items.isEmpty)
                    #expect(menu.items.contains { $0.action == #selector(ExplorerWindow.renameItem(_:)) } == !expected.isEmpty)
                    try #require([owner.history, pane.history][otherIndex] == histories[otherIndex])
                    try #require([owner.navigationIdentity, pane.navigationIdentity][otherIndex] == identities[otherIndex])
                    try #require([owner.history.location, pane.route][otherIndex] == routes[otherIndex])
                    try #require([owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder][otherIndex] == accepted[otherIndex])
                    try #require(other.selected == otherSelection)
                    try #require(other.children.compactMap { $0 as? FileBrowser }.map(ObjectIdentifier.init) == otherChildren)
                    try #require([owner.options, pane.options] == options)
                    try #require(root.viewMode == .columns && other.viewMode == .columns)
                    try #require(c.contentCalls == calls && c.sheetCalls == 0 && window.sheets.isEmpty)
                    try #require(!details.application.isOperating && details.application.operationTask == nil)
                    try #require(details.application.undoStack.isEmpty && details.application.ejecting.isEmpty)
                    try #require(try c.files.map { try Data(contentsOf: $0.url) } == contents)
                }

                try #require(child.parent === root && child.view.window === window)
                let ordinaryReads = await c.reads.snapshot()
                c.captureTasks()
                child.select(urls: [c.targets[index]])
                c.captureTasks()
                await c.settle()
                let afterReads = await c.reads.snapshot()
                #expect(Array(afterReads.dropFirst(ordinaryReads.count)) == [c.targets[index].standardizedFileURL])
                #expect((secondary ? pane.navigationIdentity : owner.navigationIdentity) != identities[index])
                #expect((secondary ? pane.route : owner.history.location) == .folder(c.targets[index].standardizedFileURL))
                #expect(root.acceptedColumnFolder == c.targets[index].standardizedFileURL)
                try #require([owner.history, pane.history][otherIndex] == histories[otherIndex])
                try #require([owner.navigationIdentity, pane.navigationIdentity][otherIndex] == identities[otherIndex])
                try #require([owner.browser.acceptedColumnFolder, pane.browser.acceptedColumnFolder][otherIndex] == accepted[otherIndex])
                try #require([owner.history.location, pane.route][otherIndex] == routes[otherIndex])
                try #require(other.selected == otherSelection)
                try #require(other.children.compactMap { $0 as? FileBrowser }.map(ObjectIdentifier.init) == otherChildren)
                try #require([owner.options, pane.options] == options)
                try #require(c.contentCalls == calls && c.sheetCalls == 0 && window.sheets.isEmpty)
                try #require(!details.application.isOperating && details.application.operationTask == nil)
                try #require(details.application.undoStack.isEmpty && details.application.ejecting.isEmpty)
                try #require(try c.files.map { try Data(contentsOf: $0.url) } == contents)
            } catch {
                await c.cleanup()
                throw error
            }
            await c.cleanup()
        }
    }
}
