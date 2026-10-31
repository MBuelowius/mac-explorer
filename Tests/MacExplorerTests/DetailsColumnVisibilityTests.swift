import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private final class ControlledDetailsListing {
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
private final class UnavailableDetailsTagSource: TagMetadataCandidateSource {
    private(set) var stopped = false
    func start(in roots: [URL], receive: @escaping @MainActor (TagMetadataQueryEvent) -> Void) -> Bool { false }
    func snapshot(maximumEntries: Int?, isCancelled: @Sendable () -> Bool) -> TagMetadataSnapshot {
        TagMetadataSnapshot(entries: [], availableRawCount: 0)
    }
    func stop() { stopped = true }
}

@MainActor
private final class DetailsVisibilityFixture {
    let root: URL
    let defaults: UserDefaults
    let application: ExplorerApp
    private let suite: String
    private let previousDelegate: (any NSApplicationDelegate)?
    private let previousAppearance: NSAppearance?
    private let windowAppearances: [(NSWindow, NSAppearance?)]
    private let preferences: [(String, Any?)]
    private var settingsWindows: [ExplorerSettings] = []
    private var tasks: [Task<Void, Never>] = []
    private var queries: [Task<TagMetadataQuery.Result, any Error>] = []
    private var listings: [ControlledDetailsListing] = []
    var changedKeys: [String] = []

    init() throws {
        suite = "DetailsColumnVisibility-\(UUID().uuidString)"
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

    func listing() -> ControlledDetailsListing {
        let listing = ControlledDetailsListing()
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

    func window(saved: SavedTab? = nil, listing: ControlledDetailsListing? = nil) -> ExplorerWindow {
        let queryFactory: ScopedTagSearchController.QueryFactory = {
            TagMetadataQuery(source: UnavailableDetailsTagSource(), policy: TagMetadataReadPolicy(
                location: { _ in .init(isDirectory: true, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: false) },
                physicalURL: { $0 }, tagNames: { _ in [] }))
        }
        let controller: ExplorerWindow
        if let listing {
            controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, gitReader: { _ in nil }, standardLocations: { [] }, scopedTagQueryFactory: queryFactory, readDirectory: listing.operation)
        } else {
            controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, gitReader: { _ in nil }, standardLocations: { [] }, scopedTagQueryFactory: queryFactory)
        }
        controller.address.readFolders = { _, _ in [] }
        controller.gitReader = { _ in nil }
        controller.window?.isReleasedWhenClosed = false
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
        for controller in application.controllers {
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
        for task in tasks { task.cancel() }
        for query in queries { query.cancel() }
        for task in tasks { await task.value }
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
private func withDetailsVisibilityFixture(_ body: @MainActor (DetailsVisibilityFixture) async throws -> Void) async throws {
    let fixture = try DetailsVisibilityFixture()
    do { try await body(fixture) }
    catch {
        await fixture.cleanup()
        throw error
    }
    await fixture.cleanup()
}

@MainActor
private func visibilityMenuItem(_ menu: NSMenu?, _ title: String) throws -> NSMenuItem {
    let menu = try #require(menu)
    return try #require(menu.items.first { $0.title == title })
}

@MainActor
private func invokeVisibilityItem(_ menu: NSMenu?, _ title: String) throws {
    let item = try visibilityMenuItem(menu, title)
    let action = try #require(item.action)
    NSApp.sendAction(action, to: item.target, from: item)
}

@MainActor
private func assertVisible(_ browser: FileBrowser, _ id: String, _ visible: Bool) {
    #expect(browser.table.tableColumn(withIdentifier: .init(id))?.isHidden == !visible)
}

@MainActor
private struct DetailsListingPane {
    let controller: ExplorerWindow
    let companion: CompanionPane?
    var browser: FileBrowser { companion?.browser ?? controller.browser }
    var location: URL? { companion?.location ?? controller.history.current }
    var task: Task<Void, Never>? { companion?.task ?? controller.listingTask }
    var menu: NSMenu? { controller.detailsColumnMenu(for: companion) }

    init(_ fixture: DetailsVisibilityFixture, source: ControlledDetailsListing, secondary: Bool, initial: URL) {
        controller = fixture.window(listing: source)
        if secondary {
            controller.openCompanion(.folder(initial), readDirectory: source.operation)
            companion = controller.companion
            companion?.address.readFolders = { _, _ in [] }
        } else {
            companion = nil
            controller.navigate(initial)
        }
    }

    func navigate(_ folder: URL, refresh: Bool = false) {
        if let companion { companion.navigate(folder, refresh: refresh) }
        else { controller.navigate(folder, refresh: refresh) }
    }

    func cancel() {
        if let companion { companion.stop() }
        else if let location { _ = controller.beginListingRequest(for: location) }
    }
}

extension AppKitWindowTests {
@Suite @MainActor
struct DetailsColumnVisibilityTests {
    @Test func settingsKeepLegacyInheritedCreatedBehaviorAndUseDefaultColumnsHeading() async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = try fixture.folder("A")
            let controller = fixture.window()
            controller.navigate(a)
            await fixture.settle()
            let identity = controller.navigationIdentity
            let settings = try fixture.settings()
            let content = try #require(settings.window?.contentView)
            @MainActor func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap { views($0) } }
            let controls = views(content)
            #expect(controls.compactMap { $0 as? NSBox }.contains { $0.title == "Default columns" })
            let toggle = try #require(controls.compactMap { $0 as? NSButton }.first { $0.title == "Date Created" })
            #expect(toggle.state == .off)
            #expect(toggle.focusRingType != .none)
            toggle.state = .on
            fixture.defaults.set(false, forKey: "column.size")
            let action = try #require(toggle.action)
            NSApp.sendAction(action, to: toggle.target, from: toggle)
            #expect(fixture.changedKeys == ["column.created"])
            assertVisible(controller.browser, "created", true)
            assertVisible(controller.browser, "size", true)
            #expect(!controller.browser.detailsColumnsAreExplicit)
            #expect(fixture.columns(a).isEmpty)
            #expect(controller.navigationIdentity == identity)
        }
    }

    @Test(arguments: [false, true])
    func attachedHeaderContextMenuKeepsItsOriginWhileTheOtherPaneIsActive(_ secondary: Bool) async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = fixture.root.appendingPathComponent("A")
            let b = fixture.root.appendingPathComponent("B")
            let primaryEntries = try fixture.entries(in: a)
            let companionEntries = try fixture.entries(in: b)
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let controller = fixture.window()
            controller.navigate(a)
            controller.openCompanion(b)
            controller.companion?.address.readFolders = { _, _ in [] }
            await fixture.settle()
            let pane = try #require(controller.companion)
            controller.browser.select(urls: [primaryEntries[0].url])
            pane.browser.select(urls: [companionEntries[0].url])
            controller.secondaryIsActive = !secondary
            let browser = secondary ? pane.browser : controller.browser
            let otherBrowser = secondary ? controller.browser : pane.browser
            let header = try #require(browser.table.headerView)
            let window = try #require(header.window)
            let primaryIdentity = controller.navigationIdentity
            let companionIdentity = pane.navigationIdentity
            let primarySelection = controller.browser.selected
            let companionSelection = pane.browser.selected
            let event = try #require(NSEvent.mouseEvent(
                with: .rightMouseDown, location: header.convert(NSPoint(x: 8, y: 4), to: nil),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 1, pressure: 0))
            let menu = try #require(header.menu(for: event))
            #expect(!menu.items.contains { $0.title == "Name" })
            try invokeVisibilityItem(menu, "Date Created")
            assertVisible(browser, "created", true)
            assertVisible(otherBrowser, "created", false)
            #expect(fixture.columns(secondary ? b : a)["created"] as? Bool == true)
            #expect(fixture.columns(secondary ? a : b).isEmpty)
            #expect(!fixture.defaults.bool(forKey: "column.created"))
            #expect(controller.navigationIdentity == primaryIdentity)
            #expect(pane.navigationIdentity == companionIdentity)
            #expect(controller.browser.selected == primarySelection)
            #expect(pane.browser.selected == companionSelection)
        }
    }

    @Test func homeAndScopedRoutesHaveNoHeaderMenuAndRejectCapturedActions() async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = try fixture.folder("A")
            let controller = fixture.window()
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            controller.navigate(a)
            controller.openCompanion(a)
            controller.companion?.address.readFolders = { _, _ in [] }
            await fixture.settle()
            let pane = try #require(controller.companion)
            let menu = controller.detailsColumnMenu()
            let companionMenu = controller.detailsColumnMenu(for: pane)
            let scope = try ScopedTagLocation(tag: "Work", roots: [a])
            controller.navigate(.scopedTag(scope))
            pane.navigate(.scopedTag(scope))
            fixture.track(controller.scopedTagSearch)
            fixture.track(pane.scopedTagSearch)
            #expect(controller.detailsColumnMenu() == nil)
            #expect(controller.detailsColumnMenu(for: pane) == nil)
            try invokeVisibilityItem(menu, "Date Created")
            try invokeVisibilityItem(companionMenu, "Set Current Columns as Default")
            controller.showHome()
            pane.navigate(.home)
            #expect(controller.detailsColumnMenu() == nil)
            #expect(controller.detailsColumnMenu(for: pane) == nil)
            #expect(fixture.columns(a).isEmpty)
            #expect(!fixture.defaults.bool(forKey: "column.created"))
        }
    }

    @Test(arguments: [false, true])
    func pendingFailureCancellationAndSupersessionRetainAcceptedColumns(_ secondary: Bool) async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = try fixture.folder("A")
            let b = try fixture.folder("B")
            let c = try fixture.folder("C")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let source = fixture.listing()
            let pane = DetailsListingPane(fixture, source: source, secondary: secondary, initial: a)
            let initial = await source.next()
            await initial.deliver(finished: true)
            initial.finish()
            await pane.task?.value
            try invokeVisibilityItem(pane.menu, "Date Created")
            let desired = pane.browser.desiredDetailsColumns
            pane.navigate(b)
            let failed = await source.next()
            #expect(pane.location == a)
            #expect(pane.browser.desiredDetailsColumns == desired)
            failed.finish(ExplorerError.notDirectory(b.path))
            await pane.task?.value
            #expect(pane.location == a)
            #expect(pane.browser.desiredDetailsColumns == desired)
            if let window = pane.controller.window, let sheet = window.attachedSheet { window.endSheet(sheet); sheet.orderOut(nil) }
            pane.navigate(b)
            let cancelled = await source.next()
            fixture.track(pane.task)
            pane.cancel()
            await cancelled.deliver(finished: true)
            cancelled.finish()
            #expect(pane.location == a)
            #expect(pane.browser.desiredDetailsColumns == desired)
            pane.navigate(b)
            let superseded = await source.next()
            fixture.track(pane.task)
            pane.navigate(c)
            let current = await source.next()
            await superseded.deliver(finished: true)
            superseded.finish()
            #expect(pane.location == a)
            #expect(pane.browser.desiredDetailsColumns == desired)
            await current.deliver(finished: true)
            current.finish()
            await pane.task?.value
            #expect(pane.location == c)
            #expect(!pane.browser.detailsColumnsAreExplicit)
            assertVisible(pane.browser, "created", false)
            #expect(fixture.columns(a)["created"] as? Bool == true)
            #expect(fixture.columns(b).isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func firstPartialAcceptanceCommitsOnceAndLaterDeliveryPreservesHeaderEdit(_ secondary: Bool) async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = try fixture.folder("A")
            let b = fixture.root.appendingPathComponent("B")
            let entries = try fixture.entries(in: b)
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            fixture.defaults.set([b.path: ["detailsColumnVisibility": ["created": true]]], forKey: "folderLayouts")
            let source = fixture.listing()
            let pane = DetailsListingPane(fixture, source: source, secondary: secondary, initial: a)
            let initial = await source.next()
            await initial.deliver(finished: true)
            initial.finish()
            await pane.task?.value
            pane.navigate(b)
            let request = await source.next()
            await request.deliver([entries[0]])
            #expect(pane.location == b)
            assertVisible(pane.browser, "created", true)
            try invokeVisibilityItem(pane.menu, "Date Created")
            await request.deliver(entries)
            await request.deliver(entries, finished: true)
            assertVisible(pane.browser, "created", false)
            #expect(fixture.columns(b)["created"] as? Bool == false)
            request.finish(ExplorerError.notDirectory(b.path))
            await pane.task?.value
            #expect(pane.location == b)
            assertVisible(pane.browser, "created", false)
        }
    }

    @Test(arguments: [false, true])
    func emptyAcceptanceUsesNewestDefaultsAndRefreshDoesNotRereadSavedOverride(_ secondary: Bool) async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = try fixture.folder("A")
            let b = try fixture.folder("B")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let source = fixture.listing()
            let pane = DetailsListingPane(fixture, source: source, secondary: secondary, initial: a)
            let initial = await source.next()
            await initial.deliver(finished: true)
            initial.finish()
            await pane.task?.value
            try invokeVisibilityItem(pane.menu, "Size")
            pane.navigate(b)
            let request = await source.next()
            fixture.defaults.set(true, forKey: "column.created")
            fixture.application.applySettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "column.created")
            assertVisible(pane.browser, "created", false)
            await request.deliver(finished: true)
            request.finish()
            await pane.task?.value
            #expect(pane.location == b)
            #expect(!pane.browser.detailsColumnsAreExplicit)
            assertVisible(pane.browser, "created", true)
            try invokeVisibilityItem(pane.menu, "Size")
            let desired = pane.browser.desiredDetailsColumns
            ExplorerSettingsValues(defaults: fixture.defaults).saveDetailsColumns(["created": false, "size": true], folder: b)
            pane.navigate(b, refresh: true)
            let refresh = await source.next()
            await refresh.deliver(finished: true)
            refresh.finish()
            await pane.task?.value
            #expect(pane.browser.desiredDetailsColumns == desired)
            assertVisible(pane.browser, "created", true)
            assertVisible(pane.browser, "size", false)
        }
    }

    @Test(arguments: [false, true])
    func rememberOffChoicesStayVolatileAndFlagChangesReresolveAcceptedFolder(_ secondary: Bool) async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = try fixture.folder("A")
            let b = try fixture.folder("B")
            fixture.defaults.set([a.path: ["detailsColumnVisibility": ["created": true]]], forKey: "folderLayouts")
            let source = fixture.listing()
            let pane = DetailsListingPane(fixture, source: source, secondary: secondary, initial: a)
            let initial = await source.next()
            await initial.deliver(finished: true)
            initial.finish()
            await pane.task?.value
            #expect(!pane.browser.detailsColumnsAreExplicit)
            assertVisible(pane.browser, "created", false)
            try invokeVisibilityItem(pane.menu, "Size")
            pane.browser.viewMode = .list
            pane.navigate(a, refresh: true)
            let refresh = await source.next()
            await refresh.deliver(finished: true)
            refresh.finish()
            await pane.task?.value
            pane.browser.viewMode = .details
            assertVisible(pane.browser, "size", false)
            #expect(fixture.columns(a)["created"] as? Bool == true)
            #expect(fixture.columns(a)["size"] == nil)
            pane.navigate(b)
            let departure = await source.next()
            await departure.deliver(finished: true)
            departure.finish()
            await pane.task?.value
            assertVisible(pane.browser, "size", true)
            pane.navigate(a)
            let returning = await source.next()
            await returning.deliver(finished: true)
            returning.finish()
            await pane.task?.value
            assertVisible(pane.browser, "created", false)
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            settings.apply(to: pane.controller, changedKey: "rememberFolderLayout")
            assertVisible(pane.browser, "created", true)
            #expect(pane.browser.detailsColumnsAreExplicit)
            fixture.defaults.set(false, forKey: "rememberFolderLayout")
            settings.apply(to: pane.controller, changedKey: "rememberFolderLayout")
            assertVisible(pane.browser, "created", false)
            #expect(!pane.browser.detailsColumnsAreExplicit)
            #expect(fixture.columns(a)["created"] as? Bool == true)
        }
    }

    @Test func initialSavedPathRefreshAndCompanionReopenResolveFolderPreferences() async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = try fixture.folder("A")
            let b = try fixture.folder("B")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            fixture.defaults.set(false, forKey: "column.tags")
            fixture.defaults.set([a.path: ["detailsColumnVisibility": ["created": true, "size": false]]], forKey: "folderLayouts")
            let seed = fixture.window()
            seed.navigate(a)
            seed.openCompanion(b)
            seed.companion?.address.readFolders = { _, _ in [] }
            await fixture.settle()
            assertVisible(seed.browser, "tags", false)
            let seedPane = try #require(seed.companion)
            assertVisible(seedPane.browser, "tags", false)
            let saved = seed.saved
            let source = fixture.listing()
            let restored = fixture.window(saved: saved, listing: source)
            restored.companion?.address.readFolders = { _, _ in [] }
            #expect(restored.browser.acceptedColumnFolder == nil)
            let request = await source.next()
            await request.deliver(finished: true)
            request.finish()
            await restored.listingTask?.value
            assertVisible(restored.browser, "created", true)
            assertVisible(restored.browser, "size", false)
            assertVisible(restored.browser, "tags", false)
            await fixture.settle()
            let pane = try #require(restored.companion)
            #expect(pane.location == b)
            #expect(!pane.browser.detailsColumnsAreExplicit)
            #expect(pane.browser.desiredDetailsColumns == ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumns)
            assertVisible(pane.browser, "created", false)
            assertVisible(pane.browser, "size", true)
            assertVisible(pane.browser, "tags", false)
            pane.navigate(a)
            await fixture.settle()
            assertVisible(pane.browser, "created", true)
            assertVisible(pane.browser, "size", false)
            assertVisible(pane.browser, "tags", false)
            fixture.defaults.set(false, forKey: "rememberFolderLayout")
            let reopened = fixture.window(saved: saved)
            await fixture.settle()
            assertVisible(reopened.browser, "created", false)
            assertVisible(reopened.browser, "size", true)
            assertVisible(reopened.browser, "tags", false)
            let reopenedPane = try #require(reopened.companion)
            assertVisible(reopenedPane.browser, "tags", false)
            #expect(!reopened.browser.detailsColumnsAreExplicit)
        }
    }

    @Test func restoredCompanionUsesEveryHiddenGlobalColumnBeforeSettingsOpen() async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = try fixture.folder("A")
            let b = try fixture.folder("B")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            fixture.defaults.set(true, forKey: "column.created")
            for id in ["kind", "size", "tags"] { fixture.defaults.set(false, forKey: "column.\(id)") }
            let seed = fixture.window()
            seed.navigate(a)
            seed.openCompanion(b)
            seed.companion?.address.readFolders = { _, _ in [] }
            await fixture.settle()
            let restored = fixture.window(saved: seed.saved)
            restored.companion?.address.readFolders = { _, _ in [] }
            await fixture.settle()
            let pane = try #require(restored.companion)
            for browser in [restored.browser, pane.browser] {
                #expect(!browser.detailsColumnsAreExplicit)
                #expect(browser.desiredDetailsColumns == ExplorerSettingsValues(defaults: fixture.defaults).defaultDetailsColumns)
                assertVisible(browser, "name", true)
                assertVisible(browser, "created", true)
                for id in ["kind", "size", "tags"] { assertVisible(browser, id, false) }
            }
            #expect(fixture.columns(a).isEmpty && fixture.columns(b).isEmpty)
        }
    }

    @Test func malformedValuesFallBackIndividuallyAndExplicitWritesPreserveUnknownMetadata() async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = try fixture.folder("A")
            let b = try fixture.folder("B")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            fixture.defaults.set(true, forKey: "column.created")
            fixture.defaults.set([a.path: ["custom": "keep", "detailsColumnVisibility": [
                "modified": false, "created": "invalid", "size": 7, "future": ["width": 73], "name": false
            ]], b.path: ["custom": "keep companion"]], forKey: "folderLayouts")
            let settings = ExplorerSettingsValues(defaults: fixture.defaults)
            let controller = fixture.window()
            controller.navigate(a)
            controller.openCompanion(b)
            controller.companion?.address.readFolders = { _, _ in [] }
            await fixture.settle()
            #expect(controller.browser.detailsColumnsAreExplicit)
            assertVisible(controller.browser, "modified", false)
            assertVisible(controller.browser, "created", true)
            assertVisible(controller.browser, "size", true)
            assertVisible(controller.browser, "name", true)
            #expect(controller.browser.table.tableColumn(withIdentifier: .init("future")) == nil)
            try invokeVisibilityItem(controller.detailsColumnMenu(), "Date Modified")
            #expect(controller.browser.desiredDetailsColumns == settings.defaultDetailsColumns)
            #expect(controller.browser.detailsColumnsAreExplicit)
            settings.saveLayout(from: controller)
            settings.saveGrouping(from: controller.browser, folder: a)
            controller.rememberFolderLayout()
            #expect(fixture.record(a)["custom"] as? String == "keep")
            #expect((fixture.columns(a)["future"] as? [String: Int])?["width"] == 73)
            #expect(fixture.columns(a)["name"] as? Bool == false)
            #expect(fixture.columns(a)["modified"] as? Bool == true)
            #expect(fixture.columns(b).isEmpty)
            #expect(fixture.record(b)["custom"] as? String == "keep companion")
            #expect(controller.companion?.browser.detailsColumnsAreExplicit == false)
        }
    }

    @Test func defaultsUpdateInheritedPanesAndPromotionCopiesDesiredFlagsWithoutReloading() async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = fixture.root.appendingPathComponent("A")
            let entries = try fixture.entries(in: a)
            let b = try fixture.folder("B")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let controller = fixture.window()
            controller.navigate(a)
            controller.openCompanion(b)
            controller.companion?.address.readFolders = { _, _ in [] }
            await fixture.settle()
            let pane = try #require(controller.companion)
            try invokeVisibilityItem(controller.detailsColumnMenu(), "Date Created")
            controller.browser.select(urls: [entries[0].url])
            controller.options.sort = .created
            controller.options.ascending = false
            controller.browser.iconGrouping = .kind
            controller.browser.iconSize = 80
            controller.browser.table.moveColumn(1, toColumn: 4)
            let order = controller.browser.table.tableColumns.map(\.identifier)
            let selection = controller.browser.selected
            let options = controller.options
            let identity = controller.navigationIdentity
            let paneIdentity = pane.navigationIdentity
            var deliveries = 0
            controller.browser.selectionChanged = { _ in deliveries += 1 }
            pane.browser.selectionChanged = { _ in deliveries += 1 }
            fixture.defaults.set(false, forKey: "column.size")
            fixture.application.applySettings(ExplorerSettingsValues(defaults: fixture.defaults), changedKey: "column.size")
            assertVisible(controller.browser, "size", true)
            assertVisible(pane.browser, "size", false)
            controller.browser.viewMode = .gallery
            let beforePromotion = deliveries
            let rowHeight = controller.browser.table.rowHeight
            try invokeVisibilityItem(controller.detailsColumnMenu(), "Set Current Columns as Default")
            #expect(fixture.defaults.bool(forKey: "column.created"))
            #expect(fixture.defaults.bool(forKey: "column.size"))
            assertVisible(controller.browser, "created", false)
            assertVisible(pane.browser, "created", true)
            assertVisible(pane.browser, "size", true)
            #expect(deliveries == beforePromotion)
            #expect(controller.navigationIdentity == identity)
            #expect(pane.navigationIdentity == paneIdentity)
            #expect(controller.options == options)
            #expect(controller.browser.selected == selection)
            #expect(controller.browser.iconGrouping == .kind)
            #expect(controller.browser.iconSize == 80)
            #expect(controller.browser.table.rowHeight == rowHeight)
            #expect(controller.browser.table.tableColumns.map(\.identifier) == order)
            #expect(controller.browser.table.allowsColumnReordering)
            #expect(fixture.columns(a)["created"] as? Bool == true)
            #expect(fixture.columns(b).isEmpty)
        }
    }

    @Test func menusKeepTheirOriginAcrossActivePaneChangesAndSameFolderSaves() async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = try fixture.folder("A")
            let b = try fixture.folder("B")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let controller = fixture.window()
            controller.navigate(a)
            controller.openCompanion(b)
            controller.companion?.address.readFolders = { _, _ in [] }
            await fixture.settle()
            let pane = try #require(controller.companion)
            let primaryMenu = controller.detailsColumnMenu()
            controller.secondaryIsActive = true
            try invokeVisibilityItem(primaryMenu, "Date Created")
            assertVisible(controller.browser, "created", true)
            assertVisible(pane.browser, "created", false)
            #expect(fixture.columns(b).isEmpty)
            pane.navigate(a)
            await fixture.settle()
            assertVisible(pane.browser, "created", true)
            let secondaryMenu = controller.detailsColumnMenu(for: pane)
            controller.secondaryIsActive = false
            try invokeVisibilityItem(secondaryMenu, "Date Created")
            assertVisible(controller.browser, "created", true)
            assertVisible(pane.browser, "created", false)
            #expect(fixture.columns(a)["created"] as? Bool == false)
            controller.rememberFolderLayout()
            #expect(fixture.columns(a)["created"] as? Bool == false)
            try invokeVisibilityItem(controller.detailsColumnMenu(), "Size")
            #expect(fixture.columns(a)["created"] as? Bool == true)
            #expect(fixture.columns(a)["size"] as? Bool == false)
            assertVisible(pane.browser, "size", true)
            controller.rememberFolderLayout()
            #expect(fixture.columns(a)["size"] as? Bool == false)
        }
    }

    @Test func staleMenusRejectNavigationReplacedPaneAndClosedOwner() async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = try fixture.folder("A")
            let b = try fixture.folder("B")
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            let controller = fixture.window()
            #expect(controller.detailsColumnMenu() == nil)
            controller.navigate(a)
            controller.openCompanion(a)
            controller.companion?.address.readFolders = { _, _ in [] }
            await fixture.settle()
            let primaryMenu = controller.detailsColumnMenu()
            let oldPane = try #require(controller.companion)
            let secondaryMenu = controller.detailsColumnMenu(for: oldPane)
            fixture.track(oldPane.task)
            controller.navigate(b)
            controller.openCompanion(b)
            controller.companion?.address.readFolders = { _, _ in [] }
            try invokeVisibilityItem(primaryMenu, "Date Created")
            try invokeVisibilityItem(secondaryMenu, "Date Created")
            await fixture.settle()
            #expect(fixture.columns(a).isEmpty)
            #expect(fixture.columns(b).isEmpty)
            let closedMenu = controller.detailsColumnMenu()
            let window = try #require(controller.window)
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
            try invokeVisibilityItem(closedMenu, "Date Created")
            #expect(fixture.columns(b).isEmpty)
            #expect(controller.detailsColumnMenu() == nil)
            // Keep the closed controller reachable for fixture cancellation and drain.
            fixture.application.controllers.append(controller)
        }
    }

    @Test func gitAvailabilityProjectsVisibilityWithoutErasingIntentOrAddingCompanionControls() async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = try fixture.folder("A")
            fixture.defaults.set(false, forKey: "column.git")
            let controller = fixture.window()
            controller.navigate(a)
            controller.openCompanion(a)
            controller.companion?.address.readFolders = { _, _ in [] }
            await fixture.settle()
            let pane = try #require(controller.companion)
            let snapshot = GitSnapshot(root: a, metadata: a.appendingPathComponent(".git"), branch: "main",
                                       author: nil, message: nil, committed: nil, changes: [:])
            controller.browser.updateGit(snapshot)
            let menu = try #require(controller.detailsColumnMenu())
            #expect(menu.items.contains { $0.title == "Git Status" })
            let companionMenu = try #require(controller.detailsColumnMenu(for: pane))
            #expect(!companionMenu.items.contains { $0.title == "Git Status" })
            #expect(!menu.items.contains { $0.title == "Name" })
            try invokeVisibilityItem(menu, "Git Status")
            assertVisible(controller.browser, "git", true)
            controller.browser.updateGit(nil)
            assertVisible(controller.browser, "git", false)
            #expect(controller.browser.desiredDetailsColumns["git"] == true)
            try invokeVisibilityItem(menu, "Git Status")
            #expect(controller.browser.desiredDetailsColumns["git"] == true)
            try invokeVisibilityItem(controller.detailsColumnMenu(), "Set Current Columns as Default")
            #expect(!fixture.defaults.bool(forKey: "column.git"))
            controller.browser.updateGit(snapshot)
            assertVisible(controller.browser, "git", true)
            try invokeVisibilityItem(controller.detailsColumnMenu(), "Git Status")
            controller.browser.updateGit(nil)
            controller.browser.updateGit(snapshot)
            assertVisible(controller.browser, "git", false)
            #expect(controller.browser.desiredDetailsColumns["git"] == false)
        }
    }

    @Test(arguments: [FileBrowser.ViewMode.gallery, .list, .columns])
    func reducedViewsKeepNameAndDesiredFlags(_ mode: FileBrowser.ViewMode) async throws {
        try await withDetailsVisibilityFixture { fixture in
            let a = try fixture.folder("A")
            let controller = fixture.window()
            controller.navigate(a)
            await fixture.settle()
            let menu = try #require(controller.detailsColumnMenu())
            #expect(menu.items.filter { !$0.isSeparatorItem }.count == 6)
            try invokeVisibilityItem(menu, "Date Created")
            try invokeVisibilityItem(controller.detailsColumnMenu(), "Date Modified")
            controller.browser.viewMode = mode
            assertVisible(controller.browser, "name", true)
            for id in DetailsColumn.allCases { assertVisible(controller.browser, id.rawValue, false) }
            #expect(controller.browser.desiredDetailsColumns["created"] == true)
            controller.browser.viewMode = .details
            assertVisible(controller.browser, "created", true)
            assertVisible(controller.browser, "modified", false)
            let created = try #require(controller.browser.table.tableColumn(withIdentifier: .init("created")))
            #expect(created.sortDescriptorPrototype?.key == "created")
            #expect(controller.browser.table.headerView != nil)
        }
    }
}
}
