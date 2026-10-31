import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private func commitColumnButtons(_ view: NSView) -> [NSButton] {
    var buttons = (view as? NSButton).map { [$0] } ?? []
    buttons += view.subviews.flatMap(commitColumnButtons)
    return buttons
}

@MainActor
private final class CommitDirectoryGate {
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
private final class CommitUnavailableTags: TagMetadataCandidateSource {
    private(set) var stopped = false
    func start(in roots: [URL], receive: @escaping @MainActor (TagMetadataQueryEvent) -> Void) -> Bool { false }
    func snapshot(maximumEntries: Int?, isCancelled: @Sendable () -> Bool) -> TagMetadataSnapshot {
        TagMetadataSnapshot(entries: [], availableRawCount: 0)
    }
    func stop() { stopped = true }
}

@MainActor
private final class CommitColumnFixture {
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
    private var listings: [CommitDirectoryGate] = []
    var changedKeys: [String] = []
    var commitGates: [CommitReadGate] = []

    init() throws {
        suite = "GitCommitColumn-\(UUID().uuidString)"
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
        let columnKeys = ["name", "modified", "created", "kind", "size", "tags", "git", "gitAuthorDetails", "gitDateDetails", "gitMessageDetails", "gitSHADetails"].map { "column.\($0)" }
        preferences = (Array(isolated.keys) + columnKeys).map { ($0, UserDefaults.standard.object(forKey: $0)) }
        for key in columnKeys { UserDefaults.standard.removeObject(forKey: key) }
        for (key, value) in isolated {
            UserDefaults.standard.set(value, forKey: key)
            defaults.set(value, forKey: key)
        }
        application = ExplorerApp(operations: FileOperations(journal: root.appendingPathComponent("operations.json")))
        nativeApplication.delegate = application
    }

    func listing() -> CommitDirectoryGate {
        let listing = CommitDirectoryGate()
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

    func window(saved: SavedTab? = nil, listing: CommitDirectoryGate? = nil) -> ExplorerWindow {
        let queryFactory: ScopedTagSearchController.QueryFactory = {
            TagMetadataQuery(source: CommitUnavailableTags(), policy: TagMetadataReadPolicy(
                location: { _ in .init(isDirectory: true, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: false) },
                physicalURL: { $0 }, tagNames: { _ in [] }))
        }
        let controller: ExplorerWindow
        if let listing {
            controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, gitReader: { _ in nil }, commitFactory: { [unowned self] in
                let gate = CommitReadGate()
                self.commitGates.append(gate)
                return GitCommitDetails(reader: gate.reader, debounce: {})
            }, standardLocations: { [] }, scopedTagQueryFactory: queryFactory, readDirectory: listing.operation)
        } else {
            controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, gitReader: { _ in nil }, commitFactory: { [unowned self] in
                let gate = CommitReadGate()
                self.commitGates.append(gate)
                return GitCommitDetails(reader: gate.reader, debounce: {})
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
            [controller.gitTask, controller.companion?.gitTask].compactMap { $0 } + Array(controller.address.folderTasks.values)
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
            tasks += [controller.listingTask, controller.gitTask, controller.companion?.gitTask, controller.companion?.task].compactMap { $0 }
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
        for gate in commitGates { gate.cancelAll() }
        for task in tasks { task.cancel() }
        for query in queries { query.cancel() }
        for task in tasks { await task.value }
        for controller in windows {
            await controller.browser.gitCommitDetails.shutdown()
            await controller.companion?.browser.gitCommitDetails.shutdown()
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
private func withCommitColumnFixture(_ body: @MainActor (CommitColumnFixture) async throws -> Void) async throws {
    let fixture = try CommitColumnFixture()
    do { try await body(fixture) }
    catch {
        await fixture.cleanup()
        throw error
    }
    await fixture.cleanup()
}

@MainActor
private func invokeCommitMenu(_ menu: NSMenu?, _ title: String) throws {
    let item = try #require(menu?.items.first { $0.title == title })
    NSApp.sendAction(try #require(item.action), to: item.target, from: item)
}

@MainActor
private func commitViewport(_ browser: FileBrowser) {
    browser.view.window?.contentView?.layoutSubtreeIfNeeded()
    browser.view.layoutSubtreeIfNeeded()
    browser.updateCommitViewport()
}

extension AppKitWindowTests {
@Suite @MainActor
struct GitCommitColumnTests {
    @Test(arguments: [false, true])
    func bothPaneWiringCacheOnlyCellsFittingAndSelection(_ companion: Bool) async throws {
        try await withCommitColumnFixture { fixture in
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
            commitViewport(browser)
            #expect(browser.gitCommitDetails !== (companion ? controller.browser.gitCommitDetails : nil))
            for id in DetailsColumn.commitColumns {
                #expect(browser.desiredDetailsColumns[id.rawValue] == true)
                #expect(fixture.defaults.object(forKey: "column.\(id.rawValue)") == nil)
            }
            let column = try #require(browser.table.tableColumn(withIdentifier: .init("gitAuthorDetails")))
            #expect(column.title == "Last Commit Author")
            #expect(column.sortDescriptorPrototype == nil)
            #expect(!column.isHidden)
            #expect(column.minWidth == 70 && column.maxWidth == 800)
            let selected = entries[1].url
            browser.select(urls: [selected])
            let history = companion ? controller.companion!.history : controller.history
            commitViewport(browser)
            let gate = fixture.commitGates[companion ? 1 : 0]
            let call = try await gate.next(), task = browser.gitCommitDetails.task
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
                #expect(cell.textField?.stringValue == browser.gitCommitDetails.cell(for: entry.url).text)
                #expect(cell.textField?.accessibilityLabel() == "Last Commit Author")
                #expect(browser.detailsPresentation().text(entry, column: .gitAuthorDetails) == cell.textField?.stringValue)
            }
            for id in DetailsColumn.commitColumns {
                let field = try #require(browser.table.tableColumn(withIdentifier: .init(id.rawValue)))
                #expect(!field.isHidden)
                #expect(field.sortDescriptorPrototype == nil)
                for (row, entry) in entries.enumerated() where call.urls.contains(entry.url) {
                    let cell = try #require(browser.tableView(browser.table, viewFor: field, row: row) as? NSTableCellView)
                    #expect(cell.textField?.stringValue == browser.gitCommitDetails.cell(for: entry.url, column: id).text)
                }
            }
            var saved: [String: CGFloat] = [:]
            let context = DetailsWidthEditContext(isCurrent: { true }, save: { saved = $0 })
            await browser.fitDetailsColumns(columns: [.gitAuthorDetails], context: context, yield: {})
            #expect(saved["gitAuthorDetails"] != nil)
            for _ in 0..<3 { commitViewport(browser) }
            #expect(gate.calls.count == 1)
            #expect(browser.selected.map(\.url) == [selected])
            #expect((companion ? controller.companion!.history : controller.history) == history)
            #expect(controller.browser.gitCommitDetails !== controller.companion?.browser.gitCommitDetails)
        }
    }

    @Test(arguments: [false, true])
    func availabilityIsCheckedWhenStaleMenuAndDefaultActionsExecute(_ companion: Bool) async throws {
        try await withCommitColumnFixture { fixture in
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
            commitViewport(browser)
            #expect(browser.gitCommitDetails.repositoryAvailable == nil)
            for id in DetailsColumn.commitColumns {
                #expect(browser.desiredDetailsColumns[id.rawValue] == true)
                #expect(fixture.defaults.object(forKey: "column.\(id.rawValue)") == nil)
            }
            let menu = controller.detailsColumnMenu(for: pane)
            #expect(menu?.items.contains { $0.title == "Last Commit Author" } == true)
            let gate = fixture.commitGates[companion ? 1 : 0]
            let call = try await gate.next(), task = browser.gitCommitDetails.task
            fixture.defaults.set(true, forKey: "column.gitAuthorDetails")
            for id in DetailsColumn.commitColumns { fixture.defaults.set(true, forKey: "column.\(id.rawValue)") }
            fixture.defaults.set(Dictionary(uniqueKeysWithValues: DetailsColumn.commitColumns.map { ($0.rawValue, 333.0) }), forKey: DetailsSizingColumn.defaultsKey)
            call.finish(nil); await task?.value
            #expect(!browser.commitColumnsAvailable)
            #expect(browser.table.tableColumn(withIdentifier: .init("gitAuthorDetails"))?.isHidden == true)
            try invokeCommitMenu(menu, "Last Commit Author")
            #expect(browser.desiredDetailsColumns["gitAuthorDetails"] == true)
            try invokeCommitMenu(menu, "Set Current Columns as Default")
            #expect(fixture.defaults.bool(forKey: "column.gitAuthorDetails"))
            #expect(ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumnWidths["gitAuthorDetails"] == 333)
            for title in ["Date Committed", "Commit Message", "Commit SHA"] { try invokeCommitMenu(menu, title) }
            for id in DetailsColumn.commitColumns {
                #expect(browser.desiredDetailsColumns[id.rawValue] == true)
                #expect(fixture.defaults.bool(forKey: "column.\(id.rawValue)"))
                #expect(ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumnWidths[id.rawValue] == 333)
                #expect(browser.table.tableColumn(withIdentifier: .init(id.rawValue))?.isHidden == true)
            }
            commitViewport(browser)
            #expect(gate.calls.count == 1)
            #expect(controller.detailsColumnMenu(for: pane)?.items.contains { $0.title == "Last Commit Author" } == false)
        }
    }

    @Test(arguments: [false, true], [false, true])
    func acceptedNavigationContextNeverReadsOldRowsAndCancellationRetainsCurrent(_ companion: Bool, _ cancellation: Bool) async throws {
        try await withCommitColumnFixture { fixture in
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
            commitViewport(browser)
            let gate = fixture.commitGates[companion ? 1 : 0]
            let old = try await gate.next(), oldTask = browser.gitCommitDetails.task
            old.finish(authorHistory(old.urls, names: old.urls.map { _ in "A author" })); await oldTask?.value
            fixture.defaults.set(true, forKey: "column.gitAuthorDetails")
            browser.editDetailsColumn(.size, visible: false)
            let staleMenu = controller.detailsColumnMenu(for: companion ? controller.companion : nil)
            if companion { controller.companion?.navigate(b) } else { controller.navigate(b) }
            try invokeCommitMenu(staleMenu, "Last Commit Author")
            try invokeCommitMenu(staleMenu, "Set Current Columns as Default")
            #expect(browser.desiredDetailsColumns["gitAuthorDetails"] == true)
            #expect(ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumns["size"] == true)
            let failed = await listing.next(), failedTask = companion ? controller.companion?.task : controller.listingTask
            let failure: any Error
            if cancellation { failure = CancellationError() } else { failure = CocoaError(.fileReadUnknown) }
            failed.finish(failure); await failedTask?.value
            if let sheet = controller.window?.attachedSheet { controller.window?.endSheet(sheet); sheet.orderOut(nil) }
            commitViewport(browser)
            #expect(browser.gitCommitDetails.cell(for: ae[0].url).text == "A author")
            #expect(gate.calls.count == 1)
            if companion { controller.companion?.navigate(b) } else { controller.navigate(b) }
            let partial = await listing.next(), partialTask = companion ? controller.companion?.task : controller.listingTask
            await partial.deliver(be, finished: false)
            commitViewport(browser)
            let read = try await gate.next(), readTask = browser.gitCommitDetails.task
            #expect(read.urls.allSatisfy { GitCommitDetails.key($0.deletingLastPathComponent()) == GitCommitDetails.key(b) })
            read.finish(authorHistory(read.urls, names: read.urls.map { _ in "B author" })); await readTask?.value
            partial.finish(failure); await partialTask?.value
            commitViewport(browser)
            #expect(browser.gitCommitDetails.cell(for: be[0].url).text == "B author")
            #expect(browser.gitCommitDetails.cell(for: ae[0].url).text.isEmpty)
            #expect(gate.calls.count == 2)
        }
    }

    @Test(arguments: DetailsColumn.commitColumns)
    func hiddenCommitWidthPromotionPreservesPreviousDefaultAndUnknownMetadata(_ id: DetailsColumn) throws {
        let suite = "AuthorPromotion-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set([id.rawValue: 321.0, "future": 42.0], forKey: DetailsSizingColumn.defaultsKey)
        let settings = ExplorerSettingsValues(defaults: defaults)
        var visibility = settings.defaultDetailsColumns
        visibility[id.rawValue] = false
        _ = settings.promoteDetailsDefaults(visibility: visibility, widths: [id.rawValue: 700], commitAvailable: true)
        #expect(settings.defaultDetailsColumns[id.rawValue] == false)
        #expect(settings.defaultDetailsColumnWidths[id.rawValue] == 321)
        #expect(defaults.dictionary(forKey: DetailsSizingColumn.defaultsKey)?["future"] as? Double == 42)
    }
}
}

extension AppKitWindowTests.GitCommitColumnTests {
    @Test(arguments: [false, true])
    func explicitAndMalformedPreferencesSurviveLoadAndRefresh(_ companion: Bool) async throws {
        try await withCommitColumnFixture { fixture in
            let folder = try fixture.folder("Preferences")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            fixture.defaults.set(false, forKey: "column.gitMessageDetails")
            fixture.defaults.set(0, forKey: "column.gitSHADetails")
            let record: [String: Any] = [
                "detailsColumnVisibility": ["gitAuthorDetails": false, "gitDateDetails": "false", "future": ["opaque": true]],
                "detailsColumnWidths": ["gitAuthorDetails": 345.0, "future": "retained"],
                "future": ["opaque": "retained"]
            ]
            fixture.defaults.set([folder.path: record], forKey: "folderLayouts")
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            #expect(settings.defaultDetailsColumns["created"] == false)
            #expect(settings.defaultDetailsColumns["git"] == true)
            for id in DetailsColumn.allCases where id != .created && id != .git && id != .gitMessageDetails {
                #expect(settings.defaultDetailsColumns[id.rawValue] == true)
            }
            let settingsWindow = try fixture.settings()
            let content = try #require(settingsWindow.window?.contentView)
            for (title, state) in [("Git", NSControl.StateValue.on), ("Last Commit Author", .on), ("Date Committed", .on),
                                   ("Commit Message", .off), ("Commit SHA", .on)] {
                let button = try #require(commitColumnButtons(content).first { $0.title == title })
                #expect(button.state == state)
            }
            let source = fixture.listing(), controller = fixture.window()
            if companion { controller.openCompanion(.folder(folder), readDirectory: source.operation) }
            else { controller.readDirectory = source.operation; controller.navigate(folder) }
            let browser = try #require(companion ? controller.companion?.browser : controller.browser)
            for refresh in [false, true] {
                if refresh {
                    if companion { controller.companion?.navigate(folder, refresh: true) }
                    else { controller.navigate(folder, refresh: true) }
                }
                let request = await source.next()
                await request.deliver(finished: true)
                request.finish()
                await (companion ? controller.companion?.task : controller.listingTask)?.value
                #expect(browser.desiredDetailsColumns["gitAuthorDetails"] == false)
                #expect(browser.desiredDetailsColumns["gitDateDetails"] == true)
                #expect(browser.desiredDetailsColumns["gitMessageDetails"] == false)
                #expect(browser.desiredDetailsColumns["gitSHADetails"] == true)
                #expect(browser.desiredDetailsWidths["gitAuthorDetails"] == 345)
                #expect((record as NSDictionary).isEqual(to: fixture.record(folder)))
                #expect(fixture.defaults.object(forKey: "column.gitAuthorDetails") == nil)
                #expect(fixture.defaults.object(forKey: "column.gitDateDetails") == nil)
                #expect(fixture.defaults.object(forKey: "column.gitMessageDetails") as? Bool == false)
                #expect(fixture.defaults.object(forKey: "column.gitSHADetails") as? Int == 0)
                for id in DetailsColumn.commitColumns {
                    #expect(browser.table.tableColumn(withIdentifier: .init(id.rawValue))?.isHidden == true)
                }
            }
            #expect(fixture.commitGates.allSatisfy { $0.calls.isEmpty })
        }
    }

    @Test func unavailablePromotionPreservesMissingFalseAndMalformedCommitDefaults() async throws {
        try await withCommitColumnFixture { fixture in
            fixture.defaults.set(false, forKey: "column.gitAuthorDetails")
            fixture.defaults.set("false", forKey: "column.gitDateDetails")
            let widths: [String: Any] = ["gitAuthorDetails": 321.0, "gitDateDetails": "opaque", "future": ["unit": "opaque"]]
            fixture.defaults.set(widths, forKey: DetailsSizingColumn.defaultsKey)
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            let visibility = Dictionary(uniqueKeysWithValues: DetailsColumn.commitColumns.map { ($0.rawValue, false) })
            let changed = settings.promoteDetailsDefaults(visibility: visibility,
                widths: Dictionary(uniqueKeysWithValues: DetailsColumn.commitColumns.map { ($0.rawValue, CGFloat(700)) }),
                commitAvailable: false)
            #expect(!changed.contains { $0.hasPrefix("column.git") })
            #expect(fixture.defaults.object(forKey: "column.gitAuthorDetails") as? Bool == false)
            #expect(fixture.defaults.object(forKey: "column.gitDateDetails") as? String == "false")
            #expect(fixture.defaults.object(forKey: "column.gitMessageDetails") == nil)
            #expect(fixture.defaults.object(forKey: "column.gitSHADetails") == nil)
            #expect((widths as NSDictionary).isEqual(to: fixture.defaults.dictionary(forKey: DetailsSizingColumn.defaultsKey) ?? [:]))
        }
    }

    @Test(arguments: [false, true], ["icons", "gallery", "list", "columns", "scope", "home", "stop", "close"])
    func leavingEligibleSurfaceSuppressesLateDelivery(_ companion: Bool, _ transition: String) async throws {
        try await withCommitColumnFixture { fixture in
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
            commitViewport(browser)
            let gate = fixture.commitGates[companion ? 1 : 0]
            let read = try await gate.next(), pending = browser.gitCommitDetails.task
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
                if let pane { pane.stop() } else { browser.gitCommitDetails.stop() }
            }
            read.finish(authorHistory(read.urls, names: read.urls.map { _ in "Late author" }))
            await pending?.value
            commitViewport(browser)
            #expect(browser.gitCommitDetails.cell(for: entries[0].url).text.isEmpty)
            for id in DetailsColumn.commitColumns { #expect(browser.gitCommitDetails.cell(for: entries[0].url, column: id).text.isEmpty) }
            #expect(gate.calls.count == 1)
            #expect(browser.gitCommitDetails.task == nil)
        }
    }

    @Test(arguments: DetailsColumn.commitColumns)
    func settingsControlDefaultsOnAndPersistsExplicitOffInBothPanes(_ id: DetailsColumn) async throws {
        try await withCommitColumnFixture { fixture in
            let controller = fixture.window()
            controller.openCompanion(.home)
            let settings = try fixture.settings()
            let content = try #require(settings.window?.contentView)
            let titles: [DetailsColumn: String] = [.gitDateDetails: "Date Committed", .gitMessageDetails: "Commit Message",
                .gitAuthorDetails: "Last Commit Author", .gitSHADetails: "Commit SHA"]
            let button = try #require(commitColumnButtons(content).first { $0.title == titles[id] })
            #expect(button.state == .on)
            #expect(button.isEnabled)
            #expect(fixture.defaults.object(forKey: "column.\(id.rawValue)") == nil)
            for browser in [controller.browser, try #require(controller.companion?.browser)] {
                #expect(browser.desiredDetailsColumns[id.rawValue] == true)
                #expect(browser.table.tableColumn(withIdentifier: .init(id.rawValue))?.isHidden == true)
            }
            button.state = .off
            NSApp.sendAction(try #require(button.action), to: button.target, from: button)
            #expect(fixture.defaults.object(forKey: "column.\(id.rawValue)") as? Bool == false)
            #expect(controller.browser.desiredDetailsColumns[id.rawValue] == false)
            #expect(controller.companion?.browser.desiredDetailsColumns[id.rawValue] == false)
            button.state = .on
            NSApp.sendAction(try #require(button.action), to: button.target, from: button)
            #expect(fixture.changedKeys == ["column.\(id.rawValue)", "column.\(id.rawValue)"])
            #expect(controller.browser.desiredDetailsColumns[id.rawValue] == true)
            #expect(controller.companion?.browser.desiredDetailsColumns[id.rawValue] == true)
            #expect(controller.browser.table.tableColumn(withIdentifier: .init(id.rawValue))?.isHidden == true)
            #expect(controller.companion?.browser.table.tableColumn(withIdentifier: .init(id.rawValue))?.isHidden == true)
            #expect(fixture.commitGates.allSatisfy { $0.calls.isEmpty })
        }
    }
}

extension AppKitWindowTests.GitCommitColumnTests {
    @Test func realTableViewportRequestsOnlyItsFirst64VisibleRows() async throws {
        try await withCommitColumnFixture { fixture in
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
            #expect(DetailsColumn.commitColumns.allSatisfy { browser.desiredDetailsColumns[$0.rawValue] == true })
            commitViewport(browser)
            let read = try await fixture.commitGates[0].next(), task = browser.gitCommitDetails.task
            let rows = browser.table.rows(in: browser.table.visibleRect)
            let expected = entries.indices.filter { rows.location != NSNotFound && NSLocationInRange($0, rows) }.prefix(64).map { entries[$0].url }
            #expect(read.urls.map(GitCommitDetails.key) == expected.map(GitCommitDetails.key))
            #expect(!read.urls.isEmpty && read.urls.count <= 64 && read.urls.count < entries.count)
            read.finish(authorHistory(read.urls)); await task?.value
        }
    }

    @Test(arguments: [false, true], [false, true])
    func obsoleteNavigationCannotRestartAcceptedCommitWork(_ companion: Bool, _ close: Bool) async throws {
        try await withCommitColumnFixture { fixture in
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
            commitViewport(browser)
            let gate = fixture.commitGates[companion ? 1 : 0]
            let author = try await gate.next(), authorTask = browser.gitCommitDetails.task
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
            commitViewport(browser)
            #expect(gate.calls.count == 1)
            #expect(browser.gitCommitDetails.task == nil)
            #expect(browser.gitCommitDetails.cell(for: entries[0].url).text.isEmpty)
        }
    }
}

extension AppKitWindowTests.GitCommitColumnTests {
    @Test(arguments: [false, true], [DetailsColumn.gitDateDetails, .gitMessageDetails, .gitSHADetails])
    func independentlyEnabledFieldsShareOneReadAndCachedToggles(_ companion: Bool, _ enabled: DetailsColumn) async throws {
        try await withCommitColumnFixture { fixture in
            for id in DetailsColumn.commitColumns {
                fixture.defaults.set(false, forKey: "column.\(id.rawValue)")
                UserDefaults.standard.set(false, forKey: "column.\(id.rawValue)")
            }
            let listing = fixture.listing(), controller = fixture.window()
            let folder = fixture.root.appendingPathComponent("CommitRows")
            let entries = try fixture.entries(in: folder)
            if companion { controller.openCompanion(.folder(folder), readDirectory: listing.operation) }
            else { controller.readDirectory = listing.operation; controller.navigate(folder) }
            let request = await listing.next()
            await request.deliver(entries, finished: true); request.finish()
            await (companion ? controller.companion?.task : controller.listingTask)?.value
            let browser = companion ? controller.companion!.browser : controller.browser
            browser.editDetailsColumn(enabled, visible: true)
            commitViewport(browser)
            let gate = fixture.commitGates[companion ? 1 : 0]
            let call = try await gate.next(), pending = browser.gitCommitDetails.task
            #expect(browser.desiredDetailsWidths[enabled.rawValue] == 200)
            browser.acceptDetailsWidths([enabled.rawValue: 377])
            var blankSaves: [[String: CGFloat]] = []
            await browser.fitDetailsColumns(columns: [DetailsSizingColumn(rawValue: enabled.rawValue)!],
                context: DetailsWidthEditContext(isCurrent: { true }, save: { blankSaves.append($0) }), yield: {})
            #expect(blankSaves.isEmpty)
            #expect(browser.desiredDetailsWidths[enabled.rawValue] == 377)
            #expect(gate.calls.count == 1)
            #expect(DetailsColumn.commitColumns.filter { browser.desiredDetailsColumns[$0.rawValue] == true } == [enabled])
            let commit = GitItemCommit(fullSHA: "1234567890abcdef1234567890abcdef12345678", authorName: "Zoë 作者",
                authorDate: Date(timeIntervalSince1970: 1_500_000_000), subject: "Fix café — 修正")
            call.finish(commitHistory(call.urls, commit: commit)); await pending?.value
            let titles: [DetailsColumn: String] = [.gitDateDetails: "Date Committed", .gitMessageDetails: "Commit Message",
                .gitAuthorDetails: "Last Commit Author", .gitSHADetails: "Commit SHA"]
            let menu = controller.detailsColumnMenu(for: companion ? controller.companion : nil)
            for id in DetailsColumn.commitColumns {
                #expect(menu?.items.contains { $0.title == titles[id] } == true)
                browser.editDetailsColumn(id, visible: true)
                let column = try #require(browser.table.tableColumn(withIdentifier: .init(id.rawValue)))
                #expect(column.title == titles[id])
                #expect(column.sortDescriptorPrototype == nil)
                #expect(!column.isHidden)
                #expect(column.minWidth == 70 && column.maxWidth == 800)
                for (row, entry) in entries.enumerated() where call.urls.contains(entry.url) {
                    let cell = try #require(browser.tableView(browser.table, viewFor: column, row: row) as? NSTableCellView)
                    let cached = browser.gitCommitDetails.cell(for: entry.url, column: id)
                    #expect(cell.textField?.stringValue == cached.text)
                    #expect(cell.toolTip == cached.tooltip)
                    #expect(browser.detailsPresentation().text(entry, column: DetailsSizingColumn(rawValue: id.rawValue)!) == cached.text)
                }
            }
            let first = try #require(call.urls.first)
            #expect(browser.gitCommitDetails.cell(for: first, column: .gitDateDetails).text == browser.detailsPresentation().dateFormatter.string(from: commit.authorDate))
            for id in DetailsColumn.commitColumns where id != .gitAuthorDetails { browser.editDetailsColumn(id, visible: false) }
            browser.editDetailsColumn(.gitAuthorDetails, visible: false)
            browser.editDetailsColumn(.gitDateDetails, visible: true)
            commitViewport(browser)
            #expect(!browser.gitCommitDetails.cell(for: first, column: .gitDateDetails).text.isEmpty)
            browser.editDetailsColumn(.gitMessageDetails, visible: true)
            browser.editDetailsColumn(.gitSHADetails, visible: true)
            #expect(gate.calls.count == 1)
            #expect(browser.gitCommitDetails.task == nil)
            let ids = browser.table.tableColumns.map { $0.identifier.rawValue }
            #expect(Array(ids.suffix(6)) == ["git", "gitDateDetails", "gitMessageDetails", "gitAuthorDetails", "gitSHADetails", "path"])
            var saved: [String: CGFloat] = [:]
            await browser.fitDetailsColumns(columns: [.gitDateDetails, .gitMessageDetails, .gitSHADetails],
                context: DetailsWidthEditContext(isCurrent: { true }, save: { saved = $0 }), yield: {})
            #expect(Set(saved.keys) == Set(["gitDateDetails", "gitMessageDetails", "gitSHADetails"]))
            #expect(gate.calls.count == 1)
        }
    }
}
