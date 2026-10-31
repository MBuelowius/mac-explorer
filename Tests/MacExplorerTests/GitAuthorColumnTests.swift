import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private final class AuthorDirectoryGate {
    @MainActor
    final class Request {
        let url: URL
        let receive: @Sendable (DirectorySnapshot) async -> Void
        var completion: CheckedContinuation<Void, any Error>?

        init(url: URL, receive: @escaping @Sendable (DirectorySnapshot) async -> Void,
             completion: CheckedContinuation<Void, any Error>) {
            self.url = url
            self.receive = receive
            self.completion = completion
        }

        func deliver(_ entries: [FileEntry] = [], finished: Bool = false) async {
            await receive(DirectorySnapshot(entries: entries, finished: finished, skipped: 0))
        }

        func finish(_ error: (any Error)? = nil) {
            guard let completion else { return }
            self.completion = nil
            if let error { completion.resume(throwing: error) }
            else { completion.resume() }
        }
    }

    private var requests: [Request] = []
    private var queued: [Request] = []
    private var waiter: CheckedContinuation<Request, Never>?
    private var cancelled = false
    var operation: DirectoryReadOperation {
        { [self] url, _, receive in try await read(url, receive: receive) }
    }

    private func read(_ url: URL, receive: @escaping @Sendable (DirectorySnapshot) async -> Void) async throws {
        guard !cancelled else { throw CancellationError() }
        try await withCheckedThrowingContinuation { completion in
            let request = Request(url: url, receive: receive, completion: completion)
            requests.append(request)
            if let waiter {
                self.waiter = nil
                waiter.resume(returning: request)
            } else { queued.append(request) }
        }
    }

    func next() async -> Request {
        if !queued.isEmpty { return queued.removeFirst() }
        return await withCheckedContinuation { waiter = $0 }
    }

    func cancelAll() {
        cancelled = true
        for request in requests { request.finish(CancellationError()) }
    }
}

@MainActor
private final class AuthorUnavailableTags: TagMetadataCandidateSource {
    private(set) var stopped = false
    func start(in roots: [URL], receive: @escaping @MainActor (TagMetadataQueryEvent) -> Void) -> Bool { false }
    func snapshot(isCancelled: @Sendable () -> Bool) -> [URL?] { [] }
    func stop() { stopped = true }
}

// All tests in this file are authored, UNRUN; the manager owns execution.
@MainActor
private final class AuthorColumnFixture {
    let root: URL
    let defaults: UserDefaults
    let application: ExplorerApp
    private let suite: String
    private let previousDelegate: (any NSApplicationDelegate)?
    private let previousAppearance: NSAppearance?
    private let windowAppearances: [(NSWindow, NSAppearance?)]
    private let preferences: [(String, Any?)]
    private var settingsWindows: [ExplorerSettings] = []
    private var windows: [ExplorerWindow] = []
    private var tasks: [Task<Void, Never>] = []
    private var queries: [Task<TagMetadataQuery.Result, any Error>] = []
    private var listings: [AuthorDirectoryGate] = []
    var changedKeys: [String] = []
    var authorGates: [AuthorReadGate] = []

    init() throws {
        suite = "GitAuthorColumn-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        root = try AppKitWindowTests.temporaryRoot(suite)
        let isolated: [String: Any] = [
            "tabs": Data(), "favorites": [String](), "recent": [String](), "recentFolders": [String](),
            "tagNames": [String](), "tagColors": [String: Int](),
            "home.widgets.hidden": ["Cloud Drives", "Locations", "Devices and Drives", "Recent Files"],
            "home.widgets.order": [String](), "sidebar.sections.hidden": ["Useful Locations", "Cloud Drives", "Locations", "Tags"],
            "sidebar.sections.order": [String](), "adaptiveLayout": false, "adaptiveFolderLayouts": [String: Bool](),
            "automaticallyFitsDetailsColumns": false, "defaultDetailsColumnWidths": [String: Double](),
            "rememberFolderLayout": false, "folderLayouts": [String: [String: Any]](), "folderBackgrounds": [String: Data](),
            "explorerTheme": "light", "explorerIconSize": 48, "explorerTextSize": 13, "compactRows": false,
            "defaultViewMode": "details", "defaultIconGrouping": "none", "defaultGroupDateUnit": "year",
            "defaultSortField": "name", "defaultSortAscending": true, "showHiddenFiles": false, "foldersFirst": true,
            "showPreviewPane": false, "showSidebar": true, "showDetailsPane": false, "alwaysOpenDualPane": false,
            "hideExtensions": false, "fileCommandOrder": [String](), "hiddenFileCommandIDs": [String](),
            "hiddenFileCommands": [String](), "fileCommandPresentation": [String: [String: Bool]]()
        ]
        let nativeApplication = NSApplication.shared
        previousDelegate = nativeApplication.delegate
        previousAppearance = nativeApplication.appearance
        windowAppearances = nativeApplication.windows.map { ($0, $0.appearance) }
        let columnKeys = ["name", "modified", "created", "kind", "size", "tags", "git", "gitAuthorDetails"].map { "column.\($0)" }
        preferences = (Array(isolated.keys) + columnKeys).map { ($0, UserDefaults.standard.object(forKey: $0)) }
        for key in columnKeys { UserDefaults.standard.removeObject(forKey: key) }
        for (key, value) in isolated {
            UserDefaults.standard.set(value, forKey: key)
            defaults.set(value, forKey: key)
        }
        application = ExplorerApp(operations: FileOperations(journal: root.appendingPathComponent("operations.json")))
        nativeApplication.delegate = application
    }

    func listing() -> AuthorDirectoryGate {
        let listing = AuthorDirectoryGate()
        listings.append(listing)
        return listing
    }

    func track(_ task: Task<Void, Never>?) {
        if let task { tasks.append(task) }
    }

    func track(_ search: ScopedTagSearchController) {
        if let task = search.deliveryTask { tasks.append(task) }
        if let query = search.queryTask { queries.append(query) }
    }

    func window(saved: SavedTab? = nil, listing: AuthorDirectoryGate? = nil) -> ExplorerWindow {
        let queryFactory: ScopedTagSearchController.QueryFactory = {
            TagMetadataQuery(source: AuthorUnavailableTags(), policy: TagMetadataReadPolicy(
                location: { _ in .init(isDirectory: true, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: false) },
                physicalURL: { $0 }, tagNames: { _ in [] }))
        }
        let controller: ExplorerWindow
        if let listing {
            controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, authorFactory: { [unowned self] in
                let gate = AuthorReadGate()
                self.authorGates.append(gate)
                return GitAuthorDetails(reader: gate.reader, debounce: {})
            }, standardLocations: { [] }, scopedTagQueryFactory: queryFactory, readDirectory: listing.operation)
        } else {
            controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, authorFactory: { [unowned self] in
                let gate = AuthorReadGate()
                self.authorGates.append(gate)
                return GitAuthorDetails(reader: gate.reader, debounce: {})
            }, standardLocations: { [] }, scopedTagQueryFactory: queryFactory, readDirectory: self.listing().operation)
        }
        controller.address.readFolders = { _, _ in [] }
        controller.gitReader = { _ in nil }
        controller.window?.isReleasedWhenClosed = false
        windows.append(controller)
        application.controllers.append(controller)
        return controller
    }

    func settings() throws -> ExplorerSettings {
        let settings = ExplorerSettings(defaults: defaults, terminalApps: [], currentFolder: { nil }) { [weak self] values, key in
            self?.changedKeys.append(key)
            self?.application.applySettings(values, changedKey: key)
        }
        settingsWindows.append(settings)
        let content = try #require(settings.window?.contentView)
        let tabs = try #require(content.subviews.compactMap { $0 as? NSTabView }.first)
        tabs.selectTabViewItem(withIdentifier: "Layout")
        return settings
    }

    func record(_ folder: URL) -> [String: Any] {
        defaults.dictionary(forKey: "folderLayouts")?[folder.standardizedFileURL.path] as? [String: Any] ?? [:]
    }

    func folder(_ name: String) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    func columns(_ folder: URL) -> [String: Any] {
        record(folder)["detailsColumnVisibility"] as? [String: Any] ?? [:]
    }

    func entries(in folder: URL) throws -> [FileEntry] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return try [0, 1].map { index in
            let file = folder.appendingPathComponent("File\(index).txt")
            try Data([65]).write(to: file)
            return try FileEntry(url: file)
        }
    }

    func settle() async {
        let listings = application.controllers.flatMap { [$0.listingTask, $0.companion?.task].compactMap { $0 } }
        tasks += listings
        for task in listings { await task.value }
        let ancillary = application.controllers.flatMap { controller in
            [controller.gitTask].compactMap { $0 } + Array(controller.address.folderTasks.values)
                + (controller.companion.map { Array($0.address.folderTasks.values) } ?? [])
        }
        tasks += ancillary
        for task in ancillary { await task.value }
    }

    func cleanup() async {
        for settings in settingsWindows { settings.close() }
        for controller in windows {
            track(controller.scopedTagSearch)
            if let pane = controller.companion { track(pane.scopedTagSearch) }
            tasks += [controller.listingTask, controller.gitTask, controller.companion?.task].compactMap { $0 }
            tasks += Array(controller.address.folderTasks.values)
            if let pane = controller.companion { tasks += Array(pane.address.folderTasks.values) }
            controller.address.cancelPendingWork()
            controller.sidebar.cancelPendingNavigation()
            controller.companion?.stop()
            controller.browser.suspendFolderSurface()
            controller.companion?.browser.suspendFolderSurface()
            controller.showHome()
            controller.headerTabs.stopTracking()
            if let window = controller.window, let sheet = window.attachedSheet { window.endSheet(sheet); sheet.orderOut(nil) }
            controller.window?.delegate = nil
            controller.close()
        }
        for listing in listings { listing.cancelAll() }
        for gate in authorGates { gate.cancelAll() }
        for task in tasks { task.cancel() }
        for query in queries { query.cancel() }
        for task in tasks { await task.value }
        for controller in windows {
            await controller.browser.gitAuthorDetails.shutdown()
            await controller.companion?.browser.gitAuthorDetails.shutdown()
        }
        for query in queries { _ = await query.result }
        application.controllers = []
        do { try FileManager.default.removeItem(at: root) }
        catch { Issue.record(error) }
        NSApp.appearance = previousAppearance
        for (window, appearance) in windowAppearances { window.appearance = appearance }
        for (key, value) in preferences { UserDefaults.standard.set(value, forKey: key) }
        defaults.removePersistentDomain(forName: suite)
        NSApp.delegate = previousDelegate
        withExtendedLifetime(application) {}
    }
}

@MainActor
private func withAuthorColumnFixture(_ body: @MainActor (AuthorColumnFixture) async throws -> Void) async throws {
    let fixture = try AuthorColumnFixture()
    do { try await body(fixture) }
    catch {
        await fixture.cleanup()
        throw error
    }
    await fixture.cleanup()
}

@MainActor
private func invokeAuthorMenu(_ menu: NSMenu?, _ title: String) throws {
    let item = try #require(menu?.items.first { $0.title == title })
    NSApp.sendAction(try #require(item.action), to: item.target, from: item)
}

@MainActor
private func authorViewport(_ browser: FileBrowser) {
    browser.view.window?.contentView?.layoutSubtreeIfNeeded()
    browser.view.layoutSubtreeIfNeeded()
    browser.updateAuthorViewport()
}

extension AppKitWindowTests {
@Suite @MainActor
struct GitAuthorColumnTests {
    @Test(arguments: [false, true])
    func bothPaneWiringCacheOnlyCellsFittingAndSelection(_ companion: Bool) async throws {
        try await withAuthorColumnFixture { fixture in
            let listing = fixture.listing()
            let controller = fixture.window(listing: listing)
            let folder = fixture.root.appendingPathComponent("Rows")
            let entries = try fixture.entries(in: folder)
            let browser: FileBrowser
            if companion {
                controller.openCompanion(.folder(folder), readDirectory: listing.operation)
                let pane = try #require(controller.companion)
                pane.address.readFolders = { _, _ in [] }
                browser = pane.browser
            } else {
                controller.navigate(folder)
                browser = controller.browser
            }
            let request = await listing.next()
            await request.deliver(entries, finished: true)
            request.finish()
            await (companion ? controller.companion?.task : controller.listingTask)?.value
            authorViewport(browser)
            #expect(browser.gitAuthorDetails !== (companion ? controller.browser.gitAuthorDetails : nil))
            #expect(fixture.authorGates.allSatisfy { $0.calls.isEmpty })
            let column = try #require(browser.table.tableColumn(withIdentifier: .init("gitAuthorDetails")))
            #expect(column.title == "Last Commit Author")
            #expect(column.sortDescriptorPrototype == nil)
            #expect(column.isHidden)
            #expect(column.minWidth == 70 && column.maxWidth == 800)
            let selected = entries[1].url
            browser.select(urls: [selected])
            let history = companion ? controller.companion!.history : controller.history
            browser.editDetailsColumn(.gitAuthorDetails, visible: true)
            authorViewport(browser)
            let gate = fixture.authorGates[companion ? 1 : 0]
            let call = await gate.next(), task = browser.gitAuthorDetails.task
            #expect(!call.urls.isEmpty)
            let rows = browser.table.rows(in: browser.table.visibleRect)
            #expect(call.urls.allSatisfy { url in
                entries.indices.contains { rows.location != NSNotFound && NSLocationInRange($0, rows) && entries[$0].url == url }
            })
            call.finish(authorHistory(call.urls, names: call.urls.map { $0.lastPathComponent + " author" }))
            await task?.value
            #expect(!column.isHidden)
            for (row, entry) in entries.enumerated() {
                let cell = try #require(browser.tableView(browser.table, viewFor: column, row: row) as? NSTableCellView)
                #expect(cell.textField?.stringValue == browser.gitAuthorDetails.cell(for: entry.url).text)
                #expect(cell.textField?.accessibilityLabel() == "Last Commit Author")
                #expect(browser.detailsPresentation().text(entry, column: .gitAuthorDetails) == cell.textField?.stringValue)
            }
            var saved: [String: CGFloat] = [:]
            let context = DetailsWidthEditContext(isCurrent: { true }, save: { saved = $0 })
            await browser.fitDetailsColumns(columns: [.gitAuthorDetails], context: context, yield: {})
            #expect(saved["gitAuthorDetails"] != nil)
            for _ in 0..<3 { authorViewport(browser) }
            #expect(gate.calls.count == 1)
            #expect(browser.selected.map(\.url) == [selected])
            #expect((companion ? controller.companion!.history : controller.history) == history)
            #expect(controller.browser.gitAuthorDetails !== controller.companion?.browser.gitAuthorDetails)
        }
    }

    @Test(arguments: [false, true])
    func availabilityIsCheckedWhenStaleMenuAndDefaultActionsExecute(_ companion: Bool) async throws {
        try await withAuthorColumnFixture { fixture in
            let listing = fixture.listing(), controller = fixture.window()
            let folder = fixture.root.appendingPathComponent("Nonrepo")
            let entries = try fixture.entries(in: folder)
            if companion { controller.openCompanion(.folder(folder), readDirectory: listing.operation) }
            else { controller.readDirectory = listing.operation; controller.navigate(folder) }
            let request = await listing.next()
            await request.deliver(entries, finished: true); request.finish()
            await (companion ? controller.companion?.task : controller.listingTask)?.value
            let browser = companion ? controller.companion!.browser : controller.browser
            let pane = companion ? controller.companion : nil
            authorViewport(browser)
            browser.editDetailsColumn(.gitAuthorDetails, visible: true)
            authorViewport(browser)
            let menu = controller.detailsColumnMenu(for: pane)
            #expect(menu?.items.contains { $0.title == "Last Commit Author" } == true)
            let gate = fixture.authorGates[companion ? 1 : 0]
            let call = await gate.next(), task = browser.gitAuthorDetails.task
            fixture.defaults.set(true, forKey: "column.gitAuthorDetails")
            fixture.defaults.set(["gitAuthorDetails": 333.0], forKey: DetailsSizingColumn.defaultsKey)
            call.finish(nil); await task?.value
            #expect(!browser.authorColumnAvailable)
            #expect(browser.table.tableColumn(withIdentifier: .init("gitAuthorDetails"))?.isHidden == true)
            try invokeAuthorMenu(menu, "Last Commit Author")
            #expect(browser.desiredDetailsColumns["gitAuthorDetails"] == true)
            try invokeAuthorMenu(menu, "Set Current Columns as Default")
            #expect(fixture.defaults.bool(forKey: "column.gitAuthorDetails"))
            #expect(ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumnWidths["gitAuthorDetails"] == 333)
            authorViewport(browser)
            #expect(gate.calls.count == 1)
            #expect(controller.detailsColumnMenu(for: pane)?.items.contains { $0.title == "Last Commit Author" } == false)
        }
    }

    @Test(arguments: [false, true], [false, true])
    func acceptedNavigationContextNeverReadsOldRowsAndCancellationRetainsCurrent(_ companion: Bool, _ cancellation: Bool) async throws {
        try await withAuthorColumnFixture { fixture in
            let listing = fixture.listing(), controller = fixture.window()
            let a = fixture.root.appendingPathComponent("A"), b = fixture.root.appendingPathComponent("B")
            let ae = try fixture.entries(in: a), be = try fixture.entries(in: b)
            if companion { controller.openCompanion(.folder(a), readDirectory: listing.operation) }
            else { controller.readDirectory = listing.operation; controller.navigate(a) }
            let first = await listing.next()
            await first.deliver(ae, finished: true); first.finish()
            await (companion ? controller.companion?.task : controller.listingTask)?.value
            let browser = companion ? controller.companion!.browser : controller.browser
            browser.editDetailsColumn(.gitAuthorDetails, visible: true)
            authorViewport(browser)
            let gate = fixture.authorGates[companion ? 1 : 0]
            let old = await gate.next(), oldTask = browser.gitAuthorDetails.task
            old.finish(authorHistory(old.urls, names: old.urls.map { _ in "A author" })); await oldTask?.value
            fixture.defaults.set(true, forKey: "column.gitAuthorDetails")
            browser.editDetailsColumn(.size, visible: false)
            let staleMenu = controller.detailsColumnMenu(for: companion ? controller.companion : nil)
            if companion { controller.companion?.navigate(b) } else { controller.navigate(b) }
            try invokeAuthorMenu(staleMenu, "Last Commit Author")
            try invokeAuthorMenu(staleMenu, "Set Current Columns as Default")
            #expect(browser.desiredDetailsColumns["gitAuthorDetails"] == true)
            #expect(ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumns["size"] == true)
            let failed = await listing.next(), failedTask = companion ? controller.companion?.task : controller.listingTask
            let failure: any Error
            if cancellation { failure = CancellationError() } else { failure = CocoaError(.fileReadUnknown) }
            failed.finish(failure); await failedTask?.value
            if let sheet = controller.window?.attachedSheet { controller.window?.endSheet(sheet); sheet.orderOut(nil) }
            authorViewport(browser)
            #expect(browser.gitAuthorDetails.cell(for: ae[0].url).text == "A author")
            #expect(gate.calls.count == 1)
            if companion { controller.companion?.navigate(b) } else { controller.navigate(b) }
            let partial = await listing.next(), partialTask = companion ? controller.companion?.task : controller.listingTask
            await partial.deliver(be, finished: false)
            authorViewport(browser)
            let read = await gate.next(), readTask = browser.gitAuthorDetails.task
            #expect(read.urls.allSatisfy { GitAuthorDetails.key($0.deletingLastPathComponent()) == GitAuthorDetails.key(b) })
            read.finish(authorHistory(read.urls, names: read.urls.map { _ in "B author" })); await readTask?.value
            partial.finish(failure); await partialTask?.value
            authorViewport(browser)
            #expect(browser.gitAuthorDetails.cell(for: be[0].url).text == "B author")
            #expect(browser.gitAuthorDetails.cell(for: ae[0].url).text.isEmpty)
            #expect(gate.calls.count == 2)
        }
    }

    @Test func hiddenAuthorWidthPromotionPreservesPreviousDefaultAndUnknownMetadata() throws {
        let suite = "AuthorPromotion-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["gitAuthorDetails": 321.0, "future": 42.0], forKey: DetailsSizingColumn.defaultsKey)
        let settings = ExplorerSettingsValues(defaults: defaults)
        var visibility = settings.defaultDetailsColumns
        visibility["gitAuthorDetails"] = false
        _ = settings.promoteDetailsDefaults(visibility: visibility, widths: ["gitAuthorDetails": 700], authorAvailable: true)
        #expect(settings.defaultDetailsColumnWidths["gitAuthorDetails"] == 321)
        #expect(defaults.dictionary(forKey: DetailsSizingColumn.defaultsKey)?["future"] as? Double == 42)
    }
}
}

extension AppKitWindowTests.GitAuthorColumnTests {
    @Test(arguments: [false, true], ["icons", "gallery", "list", "columns", "scope", "home", "stop", "close"])
    func leavingEligibleSurfaceSuppressesLateDelivery(_ companion: Bool, _ transition: String) async throws {
        try await withAuthorColumnFixture { fixture in
            let listing = fixture.listing(), controller = fixture.window()
            let folder = fixture.root.appendingPathComponent("Lifecycle")
            let entries = try fixture.entries(in: folder)
            if companion { controller.openCompanion(.folder(folder), readDirectory: listing.operation) }
            else { controller.readDirectory = listing.operation; controller.navigate(folder) }
            let request = await listing.next()
            await request.deliver(entries, finished: true); request.finish()
            await (companion ? controller.companion?.task : controller.listingTask)?.value
            let pane = companion ? controller.companion : nil
            let browser = pane?.browser ?? controller.browser
            browser.editDetailsColumn(.gitAuthorDetails, visible: true)
            authorViewport(browser)
            let gate = fixture.authorGates[companion ? 1 : 0]
            let read = await gate.next(), pending = browser.gitAuthorDetails.task
            if let mode = FileBrowser.ViewMode(rawValue: transition) { browser.viewMode = mode }
            else if transition == "scope" {
                let scope = try ScopedTagLocation(tag: "Fixture", roots: [folder])
                if let pane { pane.navigate(.scopedTag(scope)) } else { controller.navigate(.scopedTag(scope)) }
            } else if transition == "home" {
                if let pane { pane.navigate(.home) } else { controller.showHome() }
            } else if transition == "close" {
                if let pane { pane.closePane() }
                else { controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: controller.window)) }
            } else {
                if let pane { pane.stop() } else { browser.stopAuthorDetails() }
            }
            read.finish(authorHistory(read.urls, names: read.urls.map { _ in "Late author" }))
            await pending?.value
            authorViewport(browser)
            #expect(browser.gitAuthorDetails.cell(for: entries[0].url).text.isEmpty)
            #expect(gate.calls.count == 1)
            #expect(browser.gitAuthorDetails.task == nil)
        }
    }

    @Test func settingsControlIsAlwaysAvailableAndDefaultOffInBothPanes() async throws {
        try await withAuthorColumnFixture { fixture in
            let controller = fixture.window()
            controller.openCompanion(.home)
            let settings = try fixture.settings()
            func controls(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { controls($0) } }
            let content = try #require(settings.window?.contentView)
            let button = try #require(controls(content).compactMap { $0 as? NSButton }.first { $0.title == "Last Commit Author" })
            #expect(button.state == .off)
            #expect(button.isEnabled)
            button.state = .on
            NSApp.sendAction(try #require(button.action), to: button.target, from: button)
            #expect(fixture.changedKeys == ["column.gitAuthorDetails"])
            #expect(controller.browser.desiredDetailsColumns["gitAuthorDetails"] == true)
            #expect(controller.companion?.browser.desiredDetailsColumns["gitAuthorDetails"] == true)
            #expect(fixture.authorGates.allSatisfy { $0.calls.isEmpty })
        }
    }
}

extension AppKitWindowTests.GitAuthorColumnTests {
    @Test func realTableViewportRequestsOnlyItsFirst64VisibleRows() async throws {
        try await withAuthorColumnFixture { fixture in
            let listing = fixture.listing(), controller = fixture.window(listing: listing)
            let folder = try fixture.folder("Viewport")
            let entries = try (0..<100).map { index -> FileEntry in
                let url = folder.appendingPathComponent("file\(index)")
                try Data([65]).write(to: url)
                return try FileEntry(url: url)
            }
            controller.navigate(folder)
            let request = await listing.next()
            await request.deliver(entries, finished: true); request.finish()
            await controller.listingTask?.value
            let browser = controller.browser
            browser.editDetailsColumn(.gitAuthorDetails, visible: true)
            authorViewport(browser)
            let read = await fixture.authorGates[0].next(), task = browser.gitAuthorDetails.task
            let rows = browser.table.rows(in: browser.table.visibleRect)
            let expected = entries.indices.filter { rows.location != NSNotFound && NSLocationInRange($0, rows) }.prefix(64).map { entries[$0].url }
            #expect(read.urls.map(GitAuthorDetails.key) == expected.map(GitAuthorDetails.key))
            #expect(!read.urls.isEmpty && read.urls.count <= 64 && read.urls.count < entries.count)
            read.finish(authorHistory(read.urls)); await task?.value
        }
    }

    @Test(arguments: [false, true], [false, true])
    func obsoleteNavigationCannotRestartAcceptedAuthorWork(_ companion: Bool, _ close: Bool) async throws {
        try await withAuthorColumnFixture { fixture in
            let listing = fixture.listing(), controller = fixture.window()
            let a = fixture.root.appendingPathComponent("Accepted")
            let b = try fixture.folder("Pending"), c = try fixture.folder("Superseding")
            let entries = try fixture.entries(in: a)
            if companion { controller.openCompanion(.folder(a), readDirectory: listing.operation) }
            else { controller.readDirectory = listing.operation; controller.navigate(a) }
            let first = await listing.next()
            await first.deliver(entries, finished: true); first.finish()
            await (companion ? controller.companion?.task : controller.listingTask)?.value
            let pane = companion ? controller.companion : nil
            let browser = pane?.browser ?? controller.browser
            browser.editDetailsColumn(.gitAuthorDetails, visible: true)
            authorViewport(browser)
            let gate = fixture.authorGates[companion ? 1 : 0]
            let author = await gate.next(), authorTask = browser.gitAuthorDetails.task
            if let pane { pane.navigate(b) } else { controller.navigate(b) }
            let obsolete = await listing.next(), obsoleteTask = pane?.task ?? controller.listingTask
            if close {
                if let pane { pane.closePane() }
                else { controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: controller.window)) }
            } else {
                if let pane { pane.navigate(c) } else { controller.navigate(c) }
                let current = await listing.next()
                await current.deliver([], finished: true); current.finish()
                await (pane?.task ?? controller.listingTask)?.value
            }
            obsolete.finish(CancellationError()); await obsoleteTask?.value
            author.finish(authorHistory(author.urls, names: author.urls.map { _ in "Obsolete" }))
            await authorTask?.value
            authorViewport(browser)
            #expect(gate.calls.count == 1)
            #expect(browser.gitAuthorDetails.task == nil)
            #expect(browser.gitAuthorDetails.cell(for: entries[0].url).text.isEmpty)
        }
    }
}
