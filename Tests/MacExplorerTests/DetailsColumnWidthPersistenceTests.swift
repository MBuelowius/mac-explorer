import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
final class ControlledWidthListing {
    @MainActor
    final class Request {
        enum Delivery {
            case snapshot(DirectorySnapshot, CheckedContinuation<Void, Never>)
            case finish((any Error)?)
        }

        let url: URL
        private var deliveries: [Delivery] = []
        private var waiter: CheckedContinuation<Delivery, Never>?
        private var finished = false

        init(url: URL) { self.url = url }

        func deliver(_ entries: [FileEntry] = [], finished: Bool = false) async {
            guard !self.finished else { return }
            await withCheckedContinuation { continuation in
                enqueue(.snapshot(DirectorySnapshot(entries: entries, finished: finished, skipped: 0), continuation))
            }
        }

        func finish(_ error: (any Error)? = nil) {
            guard !finished else { return }
            finished = true
            enqueue(.finish(error))
        }

        func nextDelivery() async -> Delivery {
            if !deliveries.isEmpty { return deliveries.removeFirst() }
            return await withCheckedContinuation { waiter = $0 }
        }

        private func enqueue(_ delivery: Delivery) {
            if let waiter {
                self.waiter = nil
                waiter.resume(returning: delivery)
            } else { deliveries.append(delivery) }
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
        let request = Request(url: url)
        requests.append(request)
        if let waiter {
            self.waiter = nil
            waiter.resume(returning: request)
        } else { queued.append(request) }
        // Delivery must inherit the reader task's cancellation state.
        while true {
            switch await request.nextDelivery() {
            case let .snapshot(snapshot, completion):
                await receive(snapshot)
                completion.resume()
            case let .finish(error):
                if let error { throw error }
                return
            }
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
final class UnavailableWidthTagSource: TagMetadataCandidateSource {
    private(set) var stopped = false
    func start(in roots: [URL], receive: @escaping @MainActor (TagMetadataQueryEvent) -> Void) -> Bool { false }
    func snapshot(maximumEntries: Int?, isCancelled: @Sendable () -> Bool) -> TagMetadataSnapshot {
        TagMetadataSnapshot(entries: [], availableRawCount: 0)
    }
    func stop() { stopped = true }
}

@MainActor
final class DetailsWidthFixture {
    let root: URL
    let defaults: UserDefaults
    let application: ExplorerApp
    private let suite: String
    private let previousDelegate: (any NSApplicationDelegate)?
    private let previousAppearance: NSAppearance?
    private let windowAppearances: [WindowAppearanceSnapshot]
    private let preferences: [(String, Any?)]
    private var tasks: [Task<Void, Never>] = []
    private var queries: [Task<TagMetadataQuery.Result, any Error>] = []
    private var listings: [ControlledWidthListing] = []
    private var windows: [ExplorerWindow] = []
    private var standaloneBrowsers: [FileBrowser] = []

    init(tagEngine: TagMutationEngine = .init(),
         prepareTagEdit: ExplorerApp.TagPreparation? = { _, _, _ in throw TagMutationFailure.unavailableMetadata }) throws {
        suite = "DetailsColumnWidths-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        root = try AppKitWindowTests.temporaryRoot(suite)
        let isolated: [String: Any] = [
            "tabs": Data(), "favorites": [String](), "recent": [String](), "recentFolders": [String](),
            "tagNames": [String](), "tagColors": [String: Int](),
            "home.widgets.hidden": ["Cloud Drives", "Locations", "Devices and Drives", "Recent Files"],
            "home.widgets.order": [String](), "sidebar.sections.hidden": ["Useful Locations", "Cloud Drives", "Locations", "Tags"],
            "sidebar.sections.order": [String](), "adaptiveLayout": false, "adaptiveFolderLayouts": [String: Bool](),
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
        windowAppearances = nativeApplication.windows.map { WindowAppearanceSnapshot(window: $0, appearance: $0.appearance) }
        let columnKeys = ["name", "modified", "created", "kind", "size", "tags", "git", "gitAuthorDetails", "gitDateDetails", "gitMessageDetails", "gitSHADetails"].map { "column.\($0)" }
        preferences = (Array(isolated.keys) + columnKeys + [DateTimeFormat.preferenceKey]).map { ($0, UserDefaults.standard.object(forKey: $0)) }
        for key in columnKeys + [DateTimeFormat.preferenceKey] { UserDefaults.standard.removeObject(forKey: key) }
        for (key, value) in isolated {
            UserDefaults.standard.set(value, forKey: key)
            defaults.set(value, forKey: key)
        }
        application = ExplorerApp(operations: FileOperations(journal: root.appendingPathComponent("operations.json"), tagEngine: tagEngine),
            tagEngine: tagEngine, prepareTagEdit: prepareTagEdit)
        nativeApplication.delegate = application
    }

    func listing() -> ControlledWidthListing {
        let listing = ControlledWidthListing()
        listings.append(listing)
        return listing
    }

    func track(_ search: ScopedTagSearchController) {
        if let task = search.deliveryTask { tasks.append(task) }
        if let query = search.queryTask { queries.append(query) }
    }

    func track(_ browser: FileBrowser) {
        standaloneBrowsers.append(browser)
    }

    func window(saved: SavedTab? = nil, listing: ControlledWidthListing? = nil,
                commitFactory: @escaping GitCommitDetails.Factory = { GitCommitDetails.make() },
                readDirectory: DirectoryReadOperation? = nil,
                quickLookPanelAccess: QuickLookPanelAccess? = nil,
                gitReader: @escaping @Sendable (URL) async throws -> GitSnapshot? = { _ in nil }) -> ExplorerWindow {
        let queryFactory: ScopedTagSearchController.QueryFactory = {
            TagMetadataQuery(source: UnavailableWidthTagSource(), policy: TagMetadataReadPolicy(
                location: { _ in .init(isDirectory: true, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: false) },
                physicalURL: { $0 }, tagNames: { _ in [] }))
        }
        let controller: ExplorerWindow
        if let readDirectory {
            controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, gitReader: gitReader, commitFactory: commitFactory, standardLocations: { [] }, scopedTagQueryFactory: queryFactory, quickLookPanelAccess: quickLookPanelAccess ?? .native, readDirectory: readDirectory)
        } else if let listing {
            controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, gitReader: gitReader, commitFactory: commitFactory, standardLocations: { [] }, scopedTagQueryFactory: queryFactory, quickLookPanelAccess: quickLookPanelAccess ?? .native, readDirectory: listing.operation)
        } else {
            controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, gitReader: gitReader, commitFactory: commitFactory, standardLocations: { [] }, scopedTagQueryFactory: queryFactory, quickLookPanelAccess: quickLookPanelAccess ?? .native)
        }
        controller.address.readFolders = { _, _ in [] }
        controller.window?.isReleasedWhenClosed = false
        application.controllers.append(controller)
        windows.append(controller)
        return controller
    }

    func record(_ folder: URL) -> [String: Any] {
        defaults.dictionary(forKey: "folderLayouts")?[folder.standardizedFileURL.path] as? [String: Any] ?? [:]
    }

    func folder(_ name: String) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return folder
    }

    func entries(in folder: URL) throws -> [FileEntry] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return try [0, 1].map { index in
            let file = folder.appendingPathComponent("File\(index).txt")
            try Data([65]).write(to: file)
            return try FileEntry(url: file)
        }
    }

    func cleanup() async {
        for browser in standaloneBrowsers {
            tasks += [browser.detailsFitTask, browser.automaticDetailsFitTask].compactMap { $0 }
            browser.suspendFolderSurface()
        }
        application.operationTask?.cancel()
        for controller in windows {
            controller.cancelTagPreparation()
            track(controller.scopedTagSearch)
            if let pane = controller.companion { track(pane.scopedTagSearch) }
            tasks += [controller.listingTask, controller.gitTask, controller.companion?.gitTask, controller.companion?.task, controller.browser.detailsFitTask, controller.companion?.browser.detailsFitTask].compactMap { $0 }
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
        for task in tasks { task.cancel() }
        for query in queries { query.cancel() }
        for task in tasks { await task.value }
        await application.operationTask?.value
        for controller in windows {
            await controller.drainTagPreparation()
            await controller.companion?.drainGitStatus()
            await controller.browser.gitCommitDetails.shutdown()
            await controller.companion?.browser.gitCommitDetails.shutdown()
        }
        for browser in standaloneBrowsers { await browser.gitCommitDetails.shutdown() }
        for query in queries { _ = await query.result }
        // Closed fixture windows can survive the case; release their UI after work drains.
        for controller in windows {
            controller.window?.contentViewController = nil
            controller.window?.contentView = nil
        }
        application.controllers = []
        do { try FileManager.default.removeItem(at: root) }
        catch { Issue.record(error) }
        NSApp.appearance = previousAppearance
        for snapshot in windowAppearances { snapshot.window?.appearance = snapshot.appearance }
        for (key, value) in preferences { UserDefaults.standard.set(value, forKey: key) }
        defaults.removePersistentDomain(forName: suite)
        NSApp.delegate = previousDelegate
        withExtendedLifetime(application) {}
    }
}


@MainActor
func withDetailsWidthFixture(_ body: @MainActor (DetailsWidthFixture) async throws -> Void) async throws {
    let fixture = try DetailsWidthFixture()
    do { try await body(fixture) }
    catch {
        await fixture.cleanup()
        throw error
    }
    await fixture.cleanup()
}

@MainActor
func resizeDetailsColumn(_ browser: FileBrowser, _ id: String, to width: CGFloat) throws {
    let column = try #require(browser.table.tableColumn(withIdentifier: .init(id)))
    browser.beginDetailsHeaderTracking()
    let old = column.width
    column.width = width
    browser.recordDetailsResize(notifiedID: id, resizedID: id, oldWidth: old)
    browser.endDetailsHeaderTracking()
}

extension AppKitWindowTests {
@Suite @MainActor
struct DetailsColumnWidthPersistenceTests {
    @Test func sparseEditsMergeLatestRecordAndPreserveUnknownVisibilityAndGenericLayout() async throws {
        try await withDetailsWidthFixture { fixture in
            let folder = try fixture.folder("Shared")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            fixture.defaults.set([folder.path: ["future": "retained", "detailsColumnVisibility": ["size": false],
                "detailsColumnWidths": ["future": "opaque", "name": 301, "size": 91]]], forKey: "folderLayouts")
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            settings.saveDetailsColumnWidths(["name": 420], folder: folder)
            settings.saveDetailsColumnWidths(["tags": 190], folder: folder)
            settings.saveDetailsColumnWidths(["name": 480, "git": 9999, "unknown": 10], folder: folder)
            #expect(settings.detailsColumnWidths(for: folder) == ["name": 480, "size": 91, "tags": 190, "git": 800])
            settings.saveDetailsColumns(["created": true], folder: folder)
            let source = fixture.listing()
            let controller = fixture.window(listing: source)
            controller.navigate(folder)
            let request = await source.next()
            await request.deliver(finished: true)
            request.finish()
            await controller.listingTask?.value
            controller.rememberFolderLayout()
            let record = fixture.record(folder)
            let widths = try #require(record["detailsColumnWidths"] as? [String: Any])
            #expect(widths["future"] as? String == "opaque")
            #expect(widths["unknown"] == nil)
            #expect(record["future"] as? String == "retained")
            #expect(settings.detailsColumnWidths(for: folder)["name"] == 480)
            let menu = try #require(controller.detailsColumnMenu())
            let item = try #require(menu.items.first { $0.title == "Set Current Columns as Default" })
            let action = try #require(item.action)
            NSApp.sendAction(action, to: item.target, from: item)
            #expect(settings.detailsColumnWidths(for: folder)["tags"] == 190)
            #expect(controller.browser.desiredDetailsWidths["name"] == 480)
        }
    }

    @Test(arguments: [false, true], [false, true])
    func firstAcceptedPartialAndEmptyUseLatestRecordRefreshKeepsLiveEdits(companion: Bool, empty: Bool) async throws {
        try await withDetailsWidthFixture { fixture in
            let a = fixture.root.appendingPathComponent("A")
            let rows = try fixture.entries(in: a)
            let b = try fixture.folder("B")
            let source = fixture.listing()
            let controller = fixture.window(listing: companion ? nil : source)
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            settings.saveDetailsColumnWidths(["name": 310], folder: a)
            settings.saveDetailsColumnWidths(["name": 410], folder: b)
            if companion { controller.openCompanion(.folder(a), readDirectory: source.operation) }
            else { controller.navigate(a) }
            let browser = try #require(companion ? controller.companion?.browser : controller.browser)
            controller.companion?.address.readFolders = { _, _ in [] }
            let first = await source.next()
            #expect(browser.acceptedColumnFolder == nil)
            #expect(browser.desiredDetailsWidths["name"] == 250)
            settings.saveDetailsColumnWidths(["name": 330], folder: a)
            await first.deliver(empty ? [] : rows)
            #expect(browser.acceptedColumnFolder == a)
            #expect(browser.desiredDetailsWidths["name"] == 330)
            try resizeDetailsColumn(browser, "name", to: 350)
            await first.deliver(finished: true)
            first.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            #expect(browser.desiredDetailsWidths["name"] == 350)
            if companion { controller.companion?.navigate(a, refresh: true) } else { controller.navigate(a, refresh: true) }
            let refresh = await source.next()
            settings.saveDetailsColumnWidths(["name": 390], folder: a)
            await refresh.deliver(finished: true)
            refresh.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            #expect(browser.desiredDetailsWidths["name"] == 350)
            if companion { controller.companion?.navigate(b) } else { controller.navigate(b) }
            let destination = await source.next()
            #expect(browser.desiredDetailsWidths["name"] == 350)
            settings.saveDetailsColumnWidths(["name": 440], folder: b)
            await destination.deliver(finished: true)
            destination.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            #expect(browser.acceptedColumnFolder == b)
            #expect(browser.desiredDetailsWidths["name"] == 440)
        }
    }

    @Test(arguments: [false, true])
    func failureCancellationSupersessionAndLateDeliveryKeepAcceptedWidths(companion: Bool) async throws {
        try await withDetailsWidthFixture { fixture in
            let a = try fixture.folder("A")
            let b = try fixture.folder("B")
            let c = try fixture.folder("C")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            settings.saveDetailsColumnWidths(["name": 320], folder: a)
            settings.saveDetailsColumnWidths(["name": 420], folder: b)
            settings.saveDetailsColumnWidths(["name": 520], folder: c)
            let source = fixture.listing()
            let controller = fixture.window(listing: companion ? nil : source)
            if companion { controller.openCompanion(.folder(a), readDirectory: source.operation) }
            else { controller.navigate(a) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let browser = try #require(companion ? controller.companion?.browser : controller.browser)
            let initial = await source.next()
            await initial.deliver(finished: true)
            initial.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            if companion { controller.companion?.navigate(b) } else { controller.navigate(b) }
            let failed = await source.next()
            let failureTask = companion ? controller.companion?.task : controller.listingTask
            #expect(browser.desiredDetailsWidths["name"] == 320)
            failed.finish(CocoaError(.fileReadNoPermission))
            await failureTask?.value
            #expect(browser.acceptedColumnFolder == a)
            #expect(browser.desiredDetailsWidths["name"] == 320)
            if companion { controller.companion?.navigate(b) } else { controller.navigate(b) }
            let cancelled = await source.next()
            let cancelledTask = companion ? controller.companion?.task : controller.listingTask
            cancelledTask?.cancel()
            await cancelled.deliver(finished: true)
            cancelled.finish(CancellationError())
            await cancelledTask?.value
            #expect(browser.desiredDetailsWidths["name"] == 320)
            if companion { controller.companion?.navigate(b) } else { controller.navigate(b) }
            let superseded = await source.next()
            let supersededTask = companion ? controller.companion?.task : controller.listingTask
            if companion { controller.companion?.navigate(c) } else { controller.navigate(c) }
            let latest = await source.next()
            await superseded.deliver(finished: true)
            #expect(browser.desiredDetailsWidths["name"] == 320)
            await latest.deliver(finished: true)
            latest.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            await superseded.deliver(finished: true)
            superseded.finish()
            await supersededTask?.value
            #expect(browser.acceptedColumnFolder == c)
            #expect(browser.desiredDetailsWidths["name"] == 520)
        }
    }

    @Test func initialSavedTabRefreshResolvesWidthsAndCompanionReopenUsesRecord() async throws {
        try await withDetailsWidthFixture { fixture in
            let folder = try fixture.folder("Saved")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            settings.saveDetailsColumnWidths(["name": 395, "tags": 175], folder: folder)
            let source = fixture.listing()
            let saved = SavedTab(path: folder.path, options: BrowseOptions(), icons: false)
            let controller = fixture.window(saved: saved, listing: source)
            #expect(controller.browser.acceptedColumnFolder == nil)
            let request = await source.next()
            await request.deliver(finished: true)
            request.finish()
            await controller.listingTask?.value
            #expect(controller.browser.desiredDetailsWidths["name"] == 395)
            let other = fixture.listing()
            controller.openCompanion(.folder(folder), readDirectory: other.operation)
            controller.companion?.address.readFolders = { _, _ in [] }
            let first = await other.next()
            await first.deliver(finished: true)
            first.finish()
            await controller.companion?.task?.value
            let oldPane = try #require(controller.companion)
            try resizeDetailsColumn(oldPane.browser, "size", to: 155)
            let stale = try #require(controller.detailsColumnContext(for: oldPane))
            controller.openCompanion(.folder(folder), readDirectory: other.operation)
            controller.companion?.address.readFolders = { _, _ in [] }
            let replacement = await other.next()
            #expect(!stale.isCurrent())
            await replacement.deliver(finished: true)
            replacement.finish()
            await controller.companion?.task?.value
            #expect(controller.companion?.browser.desiredDetailsWidths["size"] == 155)
        }
    }

    @Test func sameFolderPanesMergeDisjointEditsLastSameColumnWinsAndRememberOffIsTransient() async throws {
        try await withDetailsWidthFixture { fixture in
            let a = try fixture.folder("A")
            let b = try fixture.folder("B")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let primary = fixture.listing()
            let secondary = fixture.listing()
            let controller = fixture.window(listing: primary)
            controller.navigate(a)
            controller.openCompanion(.folder(a), readDirectory: secondary.operation)
            controller.companion?.address.readFolders = { _, _ in [] }
            let first = await primary.next()
            let second = await secondary.next()
            await first.deliver(finished: true)
            await second.deliver(finished: true)
            first.finish()
            second.finish()
            await controller.listingTask?.value
            await controller.companion?.task?.value
            let pane = try #require(controller.companion)
            try resizeDetailsColumn(controller.browser, "name", to: 360)
            try resizeDetailsColumn(pane.browser, "size", to: 160)
            try resizeDetailsColumn(pane.browser, "name", to: 460)
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            #expect(settings.detailsColumnWidths(for: a) == ["name": 460, "size": 160])
            #expect(controller.browser.desiredDetailsWidths["name"] == 360)
            #expect(pane.browser.desiredDetailsWidths["name"] == 460)
            fixture.defaults.set(false, forKey: "rememberFolderLayout")
            settings.apply(to: controller, includeLayout: false, changedKey: "rememberFolderLayout")
            #expect(controller.browser.desiredDetailsWidths == DetailsSizingColumn.defaults)
            #expect(pane.browser.desiredDetailsWidths == DetailsSizingColumn.defaults)
            try resizeDetailsColumn(controller.browser, "name", to: 555)
            try resizeDetailsColumn(pane.browser, "size", to: 222)
            #expect((fixture.record(a)["detailsColumnWidths"] as? [String: Double])?["name"] == 460)
            controller.navigate(a, refresh: true)
            let refresh = await primary.next()
            await refresh.deliver(finished: true)
            refresh.finish()
            await controller.listingTask?.value
            #expect(controller.browser.desiredDetailsWidths["name"] == 555)
            controller.navigate(b)
            let departure = await primary.next()
            await departure.deliver(finished: true)
            departure.finish()
            await controller.listingTask?.value
            #expect(controller.browser.desiredDetailsWidths == DetailsSizingColumn.defaults)
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            settings.apply(to: controller, includeLayout: false, changedKey: "rememberFolderLayout")
            #expect(pane.browser.desiredDetailsWidths["name"] == 460)
            #expect(pane.browser.desiredDetailsWidths["size"] == 160)
        }
    }

    @Test(arguments: [false, true])
    func pendingDestinationUsesCurrentRememberFlagAndDoesNotSaveProjectedGeometry(companion: Bool) async throws {
        try await withDetailsWidthFixture { fixture in
            let a = try fixture.folder("A")
            let b = try fixture.folder("B")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            settings.saveDetailsColumnWidths(["name": 330], folder: a)
            settings.saveDetailsColumnWidths(["name": 430], folder: b)
            let source = fixture.listing()
            let controller = fixture.window(listing: companion ? nil : source)
            if companion { controller.openCompanion(.folder(a), readDirectory: source.operation) }
            else { controller.navigate(a) }
            controller.companion?.address.readFolders = { _, _ in [] }
            let browser = try #require(companion ? controller.companion?.browser : controller.browser)
            let first = await source.next()
            await first.deliver(finished: true)
            first.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            if companion { controller.companion?.navigate(b) } else { controller.navigate(b) }
            let pending = await source.next()
            fixture.defaults.set(false, forKey: "rememberFolderLayout")
            settings.apply(to: controller, includeLayout: false, changedKey: "rememberFolderLayout")
            #expect(browser.acceptedColumnFolder == a)
            #expect(browser.desiredDetailsWidths == DetailsSizingColumn.defaults)
            try resizeDetailsColumn(browser, "name", to: 355)
            await pending.deliver()
            #expect(browser.acceptedColumnFolder == b)
            #expect(browser.desiredDetailsWidths == DetailsSizingColumn.defaults)
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            settings.saveDetailsColumnWidths(["name": 475], folder: b)
            settings.apply(to: controller, includeLayout: false, changedKey: "rememberFolderLayout")
            #expect(browser.desiredDetailsWidths["name"] == 475)
            try resizeDetailsColumn(browser, "name", to: 495)
            await pending.deliver(finished: true)
            pending.finish()
            if companion { await controller.companion?.task?.value } else { await controller.listingTask?.value }
            #expect(browser.desiredDetailsWidths["name"] == 495)
            #expect(settings.detailsColumnWidths(for: a)["name"] == 330)
            #expect(settings.detailsColumnWidths(for: b)["name"] == 495)
        }
    }

    @Test func fixtureRestoresSurvivingWindowAppearanceWithoutRetainingClosedPreexistingWindow() async throws {
        let nativeApplication = NSApplication.shared
        weak var controlWindow: NSWindow?
        try autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 20, height: 20),
                styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            controlWindow = window
            try #require(nativeApplication.windows.contains { $0 === window })
            #expect(!window.isVisible)
        }
        let controlReleased = controlWindow == nil
        try #require(controlReleased,
            "AppKit must release the closed control window before fixture ownership can be tested.")

        let originalAppearance = try #require(NSAppearance(named: .darkAqua))
        let changedAppearance = try #require(NSAppearance(named: .aqua))
        let survivingWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 20, height: 20),
            styleMask: .borderless, backing: .buffered, defer: false)
        survivingWindow.isReleasedWhenClosed = false
        defer { survivingWindow.close() }
        survivingWindow.appearance = originalAppearance
        try #require(nativeApplication.windows.contains { $0 === survivingWindow })
        #expect(!survivingWindow.isVisible)

        weak var preexistingWindow: NSWindow?
        let fixture = try autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 20, height: 20),
                styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            preexistingWindow = window
            try #require(nativeApplication.windows.contains { $0 === window })
            #expect(!window.isVisible)
            return try DetailsWidthFixture()
        }
        withExtendedLifetime(fixture) {
            let preexistingReleased = preexistingWindow == nil
            #expect(preexistingReleased,
                "An appearance snapshot must not retain a closed preexisting window until fixture cleanup.")
        }
        survivingWindow.appearance = changedAppearance
        #expect(survivingWindow.appearance?.name == changedAppearance.name)
        await fixture.cleanup()
        #expect(survivingWindow.appearance?.name == originalAppearance.name)
    }
}
}
