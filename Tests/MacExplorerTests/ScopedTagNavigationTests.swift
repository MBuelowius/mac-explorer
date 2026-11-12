import AppKit
import Darwin
import QuickLookUI
import Synchronization
import Testing
@testable import ExplorerCore
@testable import MacExplorer

private actor ScopedNavigationBarrier {
    private var reached = false
    private var released = false
    private var arrival: CheckedContinuation<Void, Never>?
    private var departure: CheckedContinuation<Void, Never>?

    func pause() async {
        reached = true
        arrival?.resume(); arrival = nil
        if !released { await withCheckedContinuation { departure = $0 } }
    }

    func waitUntilReached() async {
        if !reached { await withCheckedContinuation { arrival = $0 } }
    }

    func release() {
        released = true
        departure?.resume(); departure = nil
    }
}

@MainActor
private final class ScopedNavigationSource: TagMetadataCandidateSource {
    var values: [URL?] = []
    var startsSuccessfully = true
    private(set) var starts = 0
    private(set) var stops = 0
    private(set) var observers = 0
    private(set) var roots: [URL] = []
    private(set) var snapshotLimits: [Int?] = []
    private var receiver: (@MainActor (TagMetadataQueryEvent) -> Void)?
    private var lateReceiver: (@MainActor (TagMetadataQueryEvent) -> Void)?
    private var startWaiter: CheckedContinuation<Void, Never>?

    func start(in roots: [URL], receive: @escaping @MainActor (TagMetadataQueryEvent) -> Void) -> Bool {
        starts += 1
        observers = 3
        self.roots = roots
        receiver = receive
        lateReceiver = receive
        startWaiter?.resume(); startWaiter = nil
        return startsSuccessfully
    }

    func waitUntilStarted() async {
        if starts == 0 { await withCheckedContinuation { startWaiter = $0 } }
    }

    func snapshot(maximumEntries: Int?, isCancelled: @Sendable () -> Bool) -> TagMetadataSnapshot {
        snapshotLimits.append(maximumEntries)
        let entries = isCancelled() ? [] : Array(values.prefix(maximumEntries ?? values.count))
        return TagMetadataSnapshot(entries: entries, availableRawCount: values.count)
    }
    func emit(_ event: TagMetadataQueryEvent = .finishedGathering) { receiver?(event) }
    func emitLate() { lateReceiver?(.finishedGathering) }
    func stop() { stops += 1; observers = 0; receiver = nil }
}

private final class ScopedNavigationMetadata: Sendable {
    struct State: Sendable {
        var names = [" Work "]
        var locations: [String: TagMetadataReadPolicy.Location] = [:]
        var failedTags: Set<String> = []
        var reads: [URL] = []
        var tagReads: [URL] = []
        var physicalReads: [URL] = []
        var physicalFailures: Set<String> = []
        var tagBarrier: ScopedNavigationBarrier?
    }
    let state = Mutex(State())

    var policy: TagMetadataReadPolicy {
        TagMetadataReadPolicy(location: { url in
            self.state.withLock {
                $0.reads.append(url)
                return $0.locations[url.path] ?? .init(isDirectory: true, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: false)
            }
        }, physicalURL: { url in
            try self.state.withLock {
                $0.physicalReads.append(url)
                if $0.physicalFailures.contains(url.path) { throw CocoaError(.fileReadNoPermission) }
                return url
            }
        }, tagNames: { url in
            let barrier = self.state.withLock { $0.tagReads.append(url); return $0.tagBarrier }
            await barrier?.pause()
            return try self.state.withLock {
                if $0.failedTags.contains(url.path) { throw CocoaError(.fileReadNoPermission) }
                return $0.names
            }
        })
    }
}

@MainActor
private final class ApplicationPickerDispatchProbe {
    let application: URL
    private(set) var checkbox: NSButton?
    private(set) var parent: NSWindow?
    private(set) var pickerCalls = 0
    private(set) var launches: [(urls: [URL], application: URL)] = []
    private(set) var defaults: [(application: URL, file: URL)] = []
    private(set) var errorSheets: [(error: NSError, window: NSWindow)] = []
    private(set) var errorAppModals: [NSError] = []
    private var pickerCompletion: (@MainActor (NSApplication.ModalResponse, URL?) -> Void)?
    private var launchCompletion: (@MainActor @Sendable ((any Error)?) -> Void)?
    private var defaultCompletion: (@MainActor @Sendable ((any Error)?) -> Void)?

    init(window: ExplorerWindow, application: URL, nativeErrorSheet: Bool) {
        self.application = application
        if !nativeErrorSheet {
            window.fileApplicationErrorSheet = { error, parent in
                self.errorSheets.append((error as NSError, parent))
            }
        }
        window.fileApplicationErrorAppModal = { error in
            self.errorAppModals.append(error as NSError)
        }
        window.fileApplicationPicker = { checkbox, parent, completion in
            self.pickerCalls += 1
            self.checkbox = checkbox
            self.parent = parent
            self.pickerCompletion = completion
        }
        window.fileApplicationOpen = { urls, application, completion in
            self.launches.append((urls, application))
            self.launchCompletion = completion
        }
        window.fileApplicationSetDefault = { application, file, completion in
            self.defaults.append((application, file))
            self.defaultCompletion = completion
        }
    }

    func choose(_ response: NSApplication.ModalResponse = .OK, application: URL?) throws {
        let completion = try #require(pickerCompletion)
        pickerCompletion = nil
        completion(response, application)
    }

    func finishDefault(_ error: (any Error)? = nil) throws {
        let completion = try #require(defaultCompletion)
        defaultCompletion = nil
        completion(error)
    }

    func finishLaunch(_ error: (any Error)? = nil) throws {
        let completion = try #require(launchCompletion)
        launchCompletion = nil
        completion(error)
    }

    func cancelPending() {
        let picker = pickerCompletion
        pickerCompletion = nil
        picker?(.cancel, nil)
        let setDefault = defaultCompletion
        defaultCompletion = nil
        setDefault?(CancellationError())
        let launch = launchCompletion
        launchCompletion = nil
        launch?(CancellationError())
    }

    var hasPendingCompletion: Bool {
        pickerCompletion != nil || defaultCompletion != nil || launchCompletion != nil
    }
}

@MainActor
private final class ScopedNavigationFixture {
    let application: ExplorerApp
    let root: URL
    let folder: URL
    let otherFolder: URL
    let defaults: UserDefaults
    let metadata = ScopedNavigationMetadata()
    var sources: [ScopedNavigationSource] = []
    var owners: [TagMetadataQuery] = []
    var windows: [ExplorerWindow] = []
    var finderCalls: [[URL]] = []
    var pickerCompletions: [@MainActor ([URL]?) -> Void] = []
    var barriers: [ScopedNavigationBarrier] = []
    private var applicationPickers: [ApplicationPickerDispatchProbe] = []
    private var retainedTasks: [Task<Void, Never>] = []
    private var retainedQueries: [Task<TagMetadataQuery.Result, any Error>] = []
    private let suite: String
    private let previousDelegate: (any NSApplicationDelegate)?
    private let preferences: [(String, Any?)]

    init() throws {
        let suite = "ScopedTagNavigation-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = try AppKitWindowTests.temporaryRoot(suite)
        let folder = root.appendingPathComponent("First", isDirectory: true)
        let otherFolder = root.appendingPathComponent("Second", isDirectory: true)
        for directory in [folder, otherFolder] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            try Data([65]).write(to: directory.appendingPathComponent("one.txt"))
            try Data([66]).write(to: directory.appendingPathComponent("two.txt"))
        }
        let isolated: [String: Any] = [
            "tabs": Data(), "favorites": [String](), "recent": [String](), "recentFolders": [String](),
            "tagNames": [" Work "], "tagColors": [String: Int](),
            "home.widgets.hidden": ["Cloud Drives", "Locations", "Devices and Drives", "Recent Files"],
            "home.widgets.order": [String](), "sidebar.sections.hidden": ["Useful Locations", "Cloud Drives", "Locations"],
            "sidebar.sections.order": [String](), "adaptiveLayout": false, "adaptiveFolderLayouts": [String: Bool](),
            "rememberFolderLayout": false, "folderLayouts": [String: [String: Any]](), "folderBackgrounds": [String: Data](),
            "explorerIconSize": 48, "explorerTextSize": 13, "compactRows": false,
            "defaultViewMode": "details", "defaultIconGrouping": "none", "defaultGroupDateUnit": "year",
            "defaultSortField": "name", "defaultSortAscending": true, "showHiddenFiles": false, "foldersFirst": true,
            "showPreviewPane": false, "showSidebar": true, "showDetailsPane": false, "alwaysOpenDualPane": false,
            "hideExtensions": false, "column.git": true, "fileCommandOrder": [String](), "hiddenFileCommandIDs": [String](),
            "hiddenFileCommands": [String](), "fileCommandPresentation": [String: [String: Bool]](),
            "switchToNewTab": true, "confirmClosingMultipleTabs": false
        ]
        let previousDelegate = NSApplication.shared.delegate
        let preferences = isolated.keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        for (key, value) in isolated { UserDefaults.standard.set(value, forKey: key); defaults.set(value, forKey: key) }
        let tagEngine = TagMutationEngine(policy: TagMetadataReadPolicy(
            location: { _ in .init(isDirectory: true, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: false) },
            physicalURL: { $0 }, tagNames: { _ in throw TagMutationFailure.unavailableMetadata }),
            io: TagMutationIO(open: { _ in throw TagMutationFailure.unavailableMetadata }, close: { _ in },
                status: { _ in throw TagMutationFailure.unavailableMetadata },
                pathStatus: { _ in throw TagMutationFailure.unavailableMetadata },
                read: { _ in throw TagMutationFailure.unavailableMetadata },
                write: { _, _, _ in throw TagMutationFailure.unavailableMetadata }), recognizedRoots: [])
        let application = ExplorerApp(operations: FileOperations(journal: root.appendingPathComponent("operations.json"), tagEngine: tagEngine),
            tagEngine: tagEngine, prepareTagEdit: { urls, roots, _ in
                let scope = TagMutationScope(roots: roots.map { .init(logical: $0, physical: $0) }, exclusions: [], recognizedRoots: [])
                let identity = FileTags.Identity(device: 1, inode: 1, type: UInt16(S_IFREG),
                    birthSeconds: 1, birthNanoseconds: 0, generation: 1)
                return TagEditSession(scope: scope, snapshots: urls.map {
                    FileTags.Snapshot(logicalURL: $0, identity: identity, raw: .absent, tags: [])
                })
            })
        self.suite = suite
        self.defaults = defaults
        self.root = root
        self.folder = folder
        self.otherFolder = otherFolder
        self.previousDelegate = previousDelegate
        self.preferences = preferences
        self.application = application
        NSApp.delegate = application
        application.windowFactory = { [unowned self] saved in self.makeWindow(saved: saved) }
    }

    func makeQuery() -> TagMetadataQuery {
        let source = ScopedNavigationSource()
        let owner = TagMetadataQuery(source: source, policy: metadata.policy)
        sources.append(source); owners.append(owner)
        return owner
    }

    func makeWindow(saved: SavedTab? = nil) -> ExplorerWindow {
        let controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, gitReader: { _ in nil }, standardLocations: { [] },
            scopedTagQueryFactory: { [unowned self] in self.makeQuery() },
            scopedTagDirectoryPicker: { [unowned self] _, completion in self.pickerCompletions.append(completion) },
            finderDispatch: { [unowned self] in self.finderCalls.append($0) })
        controller.address.readFolders = { _, _ in [] }
        controller.companion?.address.readFolders = { _, _ in [] }
        controller.window?.isReleasedWhenClosed = false
        windows.append(controller)
        retainWork(controller)
        return controller
    }

    func window(saved: SavedTab? = nil) -> ExplorerWindow {
        let controller = makeWindow(saved: saved)
        application.controllers.append(controller)
        return controller
    }

    func scope(_ tag: String = " Work ", roots: [URL]? = nil) throws -> ScopedTagLocation {
        try ScopedTagLocation(tag: tag, roots: roots ?? [folder])
    }

    func pane(_ controller: ExplorerWindow, companion: Bool) throws -> ScopedTagSearchController {
        if companion { return try #require(controller.companion).scopedTagSearch }
        return controller.scopedTagSearch
    }

    func openScope(_ controller: ExplorerWindow, companion: Bool, scope: ScopedTagLocation) {
        retainWork(controller)
        if companion {
            if let pane = controller.companion { pane.navigate(.scopedTag(scope)) }
            else { controller.openCompanion(.scopedTag(scope)) }
            controller.secondaryIsActive = true
        }
        else { controller.secondaryIsActive = false; controller.navigate(.scopedTag(scope)) }
        retainWork(controller)
    }

    func finish(_ controller: ScopedTagSearchController, values: [URL?]) async throws {
        let owner = try #require(controller.queryOwner)
        let index = try #require(owners.firstIndex(where: { $0 === owner }))
        let source = sources[index]
        source.values = values
        await source.waitUntilStarted()
        source.emit()
        await controller.deliveryTask?.value
    }

    func folderPanes(_ controller: ExplorerWindow) async {
        controller.navigate(folder)
        await controller.listingTask?.value
        controller.openCompanion(otherFolder)
        controller.companion?.address.readFolders = { _, _ in [] }
        await controller.companion?.task?.value
        controller.browser.select(urls: [folder.appendingPathComponent("one.txt")])
        controller.companion?.browser.select(urls: [otherFolder.appendingPathComponent("one.txt")])
        controller.secondaryIsActive = false
    }

    func applicationPicker(_ controller: ExplorerWindow, nativeErrorSheet: Bool = false) -> ApplicationPickerDispatchProbe {
        let probe = ApplicationPickerDispatchProbe(window: controller,
            application: root.appendingPathComponent("Captured.app"), nativeErrorSheet: nativeErrorSheet)
        applicationPickers.append(probe)
        return probe
    }

    func pickerSelection(_ controller: ExplorerWindow, types: [String], directory: Bool = false) throws -> [FileEntry] {
        let folder = try #require(controller.commandLocation)
        let entries = try types.enumerated().map { index, type in
            let url = folder.appendingPathComponent("picker-\(index)", isDirectory: directory)
            if directory { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false) }
            else { try Data([65]).write(to: url) }
            return FileEntry(url: url, id: url.path, name: url.lastPathComponent, isDirectory: directory,
                isPackage: false, isSymbolicLink: false, isPlaceholder: false, size: directory ? 0 : 1,
                modified: .distantPast, created: .distantPast, kind: directory ? "Folder" : "Fixture file",
                typeIdentifier: type, tags: [])
        }
        controller.commandBrowser.display(entries, directory: folder)
        controller.commandBrowser.select(urls: entries.map(\.url))
        return entries
    }

    func changePickerContext(_ controller: ExplorerWindow, secondary: Bool, change: String) async throws {
        retainWork(controller)
        switch change {
        case "folder":
            if secondary { controller.companion?.navigate(folder) }
            else { controller.navigate(otherFolder) }
        case "home":
            if secondary { controller.companion?.navigate(.home) } else { controller.showHome() }
        case "scope": openScope(controller, companion: secondary, scope: try scope())
        case "pane": controller.secondaryIsActive = !secondary
        case "replace":
            if secondary {
                let oldPane = try #require(controller.companion)
                controller.openCompanion(otherFolder)
                controller.companion?.address.readFolders = { _, _ in [] }
                #expect(oldPane.isClosed && controller.companion !== oldPane)
            } else {
                controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
                let replacement = window()
                await folderPanes(replacement)
                #expect(replacement !== controller && controller.isClosed)
            }
        default:
            if secondary { controller.companion?.closePane() }
            else { controller.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
        }
        retainWork(controller)
    }

    func changeLiveApplicationContext(_ controller: ExplorerWindow, secondary: Bool, change: String) async throws {
        if change == "window" {
            let other = window()
            #expect(application.active === other && !other.isClosed)
        } else if change == "paneClose" {
            retainWork(controller)
            let pane = try #require(controller.companion)
            pane.closePane()
            #expect(pane.isClosed)
        } else {
            try await changePickerContext(controller, secondary: secondary, change: change)
        }
        #expect(!controller.isClosed)
    }

    func retainWork(_ controller: ExplorerWindow) {
        retainedTasks += [controller.listingTask, controller.gitTask, controller.companion?.gitTask, controller.companion?.task].compactMap { $0 }
        retainedTasks += Array(controller.address.folderTasks.values)
        if let companion = controller.companion { retainedTasks += Array(companion.address.folderTasks.values) }
        for search in [controller.scopedTagSearch, controller.companion?.scopedTagSearch].compactMap({ $0 }) {
            if let task = search.deliveryTask { retainedTasks.append(task) }
            if let task = search.queryTask { retainedQueries.append(task) }
        }
    }

    func cleanup() async {
        NSApp.delegate = application
        for picker in applicationPickers {
            picker.cancelPending()
            #expect(!picker.hasPendingCompletion)
        }
        if let task = application.operationTask { task.cancel(); await task.value }
        for barrier in barriers { await barrier.release() }
        for controller in windows {
            retainWork(controller)
            for sheet in controller.window?.sheets ?? [] { controller.window?.endSheet(sheet, returnCode: .cancel) }
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            controller.window?.delegate = nil
            controller.close()
        }
        for controller in windows { await controller.drainTagPreparation() }
        for owner in owners { owner.cancel() }
        for task in retainedTasks { task.cancel(); await task.value }
        for task in retainedQueries { task.cancel(); _ = await task.result }
        for owner in owners { await owner.pendingMetadataWork?.value }
        #expect(sources.allSatisfy { $0.observers == 0 })
        // Closed fixture windows can survive the case; release their UI after work drains.
        for controller in windows {
            controller.window?.contentViewController = nil
            controller.window?.contentView = nil
        }
        application.controllers = []
        await Task.yield()
        do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
        for (key, value) in preferences { UserDefaults.standard.set(value, forKey: key) }
        defaults.removePersistentDomain(forName: suite)
        NSApp.delegate = previousDelegate
        withExtendedLifetime(application) {}
    }
}

@MainActor
private func withScopedNavigationFixture(_ body: @MainActor (ScopedNavigationFixture) async throws -> Void) async throws {
    let fixture = try ScopedNavigationFixture()
    do { try await body(fixture) }
    catch { await fixture.cleanup(); throw error }
    await fixture.cleanup()
}

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct ScopedTagNavigationTests {
    @Test func sharedControllersPassGatheringBudgetAndRejectOldDeadlineDelivery() async throws {
        _ = NSApplication.shared
        let metadata = ScopedNavigationMetadata()
        let root = URL(fileURLWithPath: "/scoped-controller-fixture", isDirectory: true)
        let first = try ScopedTagLocation(tag: " Work ", roots: [root])
        let next = try ScopedTagLocation(tag: "Other", roots: [root])
        var durations: [Duration] = []
        var expirations: [@MainActor () -> Void] = []
        var deadlines: [Task<Void, Never>] = []
        var sources: [ScopedNavigationSource] = []
        var owners: [TagMetadataQuery] = []
        var queries: [Task<TagMetadataQuery.Result, any Error>] = []
        var deliveries: [Task<Void, Never>] = []
        let factory: ScopedTagSearchController.QueryFactory = {
            let source = ScopedNavigationSource()
            let owner = TagMetadataQuery(source: source, policy: metadata.policy, gatheringDeadline: { duration, expire in
                durations.append(duration)
                expirations.append(expire)
                let task = Task<Void, Never> {}
                deadlines.append(task)
                return task
            })
            sources.append(source)
            owners.append(owner)
            return owner
        }
        // Both native panes use this same controller and start call.
        let primary = ScopedTagSearchController(queryFactory: factory, finderDispatch: { _ in })
        let companion = ScopedTagSearchController(queryFactory: factory, finderDispatch: { _ in })
        @MainActor func drain() async {
            primary.stop(); companion.stop()
            for owner in owners { owner.cancel() }
            for query in queries { query.cancel(); _ = await query.result }
            for delivery in deliveries { delivery.cancel(); await delivery.value }
            for owner in owners { await owner.pendingMetadataWork?.value }
            for deadline in deadlines { await deadline.value }
        }
        do {
            for controller in [primary, companion] {
                controller.isCurrentRoute = { $0 == first || $0 == next }
                controller.start(first)
                queries.append(try #require(controller.queryTask))
                deliveries.append(try #require(controller.deliveryTask))
                let source = try #require(sources.last)
                await source.waitUntilStarted()
                #expect(durations.last == .seconds(15))
                let oldExpiry = try #require(expirations.last)
                let oldDeadline = try #require(deadlines.last)
                let oldRequest = try #require(controller.state.request)
                oldExpiry()
                await controller.deliveryTask?.value
                #expect(controller.state.result?.completion == .gatheringTimedOut)
                #expect(controller.resultsView.statusField.stringValue.contains("Search time limit reached."))
                #expect(oldDeadline.isCancelled && source.observers == 0)
                controller.start(next)
                queries.append(try #require(controller.queryTask))
                deliveries.append(try #require(controller.deliveryTask))
                let replacement = try #require(sources.last)
                await replacement.waitUntilStarted()
                let request = try #require(controller.state.request)
                #expect(request.id != oldRequest.id)
                oldExpiry()
                source.emitLate()
                #expect(controller.state.request?.id == request.id && controller.state.phase == .loading)
                #expect(replacement.snapshotLimits.isEmpty)
                expirations[expirations.count - 1]()
                await controller.deliveryTask?.value
                #expect(controller.state.result?.completion == .gatheringTimedOut)
                #expect(replacement.snapshotLimits == [10_000])
            }
            #expect(durations == Array(repeating: .seconds(15), count: 4))
            #expect(deadlines.allSatisfy { $0.isCancelled })
            #expect(metadata.state.withLock { $0.tagReads.isEmpty })
        } catch { await drain(); throw error }
        await drain()
    }

    @Test(arguments: [false, true], ["loading", "empty", "failed", "populated", "cancelled"])
    func scopedFocusOwnsCommandsBeforeSelection(_ secondary: Bool, _ phase: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let controller = fixture.window()
            controller.gitReader = { _ in nil }
            await fixture.folderPanes(controller)
            let companion = try #require(controller.companion)
            let otherBrowser = secondary ? controller.browser : companion.browser
            let retainedSelection = otherBrowser.selected
            let scope = try fixture.scope()
            fixture.openScope(controller, companion: secondary, scope: scope)
            let search = try fixture.pane(controller, companion: secondary)
            switch phase {
            case "empty": try await fixture.finish(search, values: [])
            case "populated": try await fixture.finish(search, values: [fixture.folder.appendingPathComponent("match")])
            case "failed": search.unavailable(scope, reason: "Fixture failure")
            case "cancelled": search.cancelSearch()
            default: break
            }
            let window = try #require(controller.window)
            window.contentView?.layoutSubtreeIfNeeded()
            search.resultsView.layoutSubtreeIfNeeded()
            #expect(search.resultsView.table.frame.height > 0)
            let document = try #require(search.resultsView.scroll.documentView)
            let surfaces: [NSView] = [search.resultsView.table, document, search.resultsView,
                                      search.view, search.resultsView.statusField, search.refreshButton]
            let focusable = surfaces.filter(\.acceptsFirstResponder)
            try #require(focusable.contains { $0 === search.resultsView.table })
            let content = try #require(window.contentView)
            for surface in focusable {
                window.makeFirstResponder(nil)
                controller.secondaryIsActive = !secondary
                controller.validateCommands()
                let folderSort = try #require(Self.buttons(in: content).first { $0.identifier?.rawValue == "sort" })
                try #require(folderSort.isEnabled)
                #expect(!otherBrowser.selected.isEmpty)
                _ = surface.hitTest(.zero)
                #expect(controller.secondaryIsActive == !secondary)
                #expect(window.makeFirstResponder(surface))
                #expect(window.firstResponder !== window)
                try #require(controller.secondaryIsActive == secondary,
                    "Focus surface: \(type(of: surface)); accepts: \(surface.acceptsFirstResponder); responder: \(String(describing: window.firstResponder.map { type(of: $0) }))")
                try #require(controller.commandRoute == .scopedTag(scope) && !controller.fileCommandsAllowed)
                let scopedSort = try #require(Self.buttons(in: content).first { $0.identifier?.rawValue == "sort" })
                #expect(!scopedSort.isEnabled)
                let duplicate = NSMenuItem(title: "Duplicate", action: #selector(ExplorerWindow.duplicateItems(_:)), keyEquivalent: "")
                try #require(!controller.validateMenuItem(duplicate))
                controller.duplicateItems(nil)
                controller.quickLook(nil)
                #expect(!fixture.application.isOperating && fixture.application.records.isEmpty)
                #expect(otherBrowser.selected == retainedSelection)
                #expect(Self.textFields(in: controller.inspector.view).map(\.stringValue).contains("Select an item"))
                #expect(Self.textFields(in: controller.filePreview.view).map(\.stringValue).contains("Select a file to preview"))
            }
            // These background handlers do not enter AppKit's mouse tracking loop.
            // Physical table/text/button clicking remains a manager native gate.
            for surface in [document, search.resultsView, search.view] {
                window.makeFirstResponder(nil)
                controller.secondaryIsActive = !secondary
                controller.validateCommands()
                let event = try #require(NSEvent.mouseEvent(with: .leftMouseDown, location: .zero,
                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                surface.mouseDown(with: event)
                #expect(controller.secondaryIsActive == secondary && !controller.fileCommandsAllowed)
                let scopedSort = try #require(Self.buttons(in: content).first { $0.identifier?.rawValue == "sort" })
                #expect(!scopedSort.isEnabled)
                controller.duplicateItems(nil)
                #expect(!fixture.application.isOperating && fixture.application.records.isEmpty)
                #expect(otherBrowser.selected == retainedSelection)
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.folder.path).sorted() == ["one.txt", "two.txt"])
            #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.otherFolder.path).sorted() == ["one.txt", "two.txt"])
        }
    }

    @Test(arguments: [false, true])
    func primaryGitDeliveryRespectsCurrentSharedInspectorOwner(_ activateCompanionScope: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let controller = fixture.window()
            controller.gitReader = { _ in nil }
            await fixture.folderPanes(controller)
            await controller.gitTask?.value
            controller.secondaryIsActive = false
            let selected = controller.browser.selected
            let entry = try #require(selected.first)
            let barrier = ScopedNavigationBarrier()
            fixture.barriers.append(barrier)
            let snapshot = GitSnapshot(root: fixture.folder, metadata: fixture.folder.appendingPathComponent(".git"),
                branch: "held-primary-git", author: nil, message: "Fixture commit", committed: nil,
                changes: [entry.url.path: GitChange(index: " ", worktree: "M")])
            controller.gitReader = { _ in await barrier.pause(); return snapshot }
            controller.refreshGit(nil)
            let delivery = try #require(controller.gitTask)
            fixture.retainWork(controller)
            await barrier.waitUntilReached()
            if activateCompanionScope {
                fixture.openScope(controller, companion: true, scope: try fixture.scope())
                #expect(Self.textFields(in: controller.inspector.view).map(\.stringValue).contains("Select an item"))
            }
            let icon = try #require(Self.imageViews(in: controller.inspector.view).first)
            let imageBeforeDelivery = icon.image
            await barrier.release()
            await delivery.value
            #expect(controller.gitSnapshot?.branch == snapshot.branch)
            #expect(controller.browser.table.tableColumn(withIdentifier: .init("git"))?.isHidden == false)
            #expect(controller.browser.selected == selected)
            let fields = Self.textFields(in: controller.inspector.view).map(\.stringValue)
            let quickLook = try #require(Self.buttons(in: controller.inspector.view).first { $0.title == "Quick Look" })
            if activateCompanionScope {
                #expect(fields.contains("Select an item") && !fields.contains(entry.name))
                #expect(!fields.contains { $0.contains(snapshot.branch) })
                #expect(!quickLook.isEnabled)
                #expect(icon.image === imageBeforeDelivery)
                #expect(controller.secondaryIsActive && controller.commandRoute.scopedTag != nil)
                #expect(Self.textFields(in: controller.filePreview.view).map(\.stringValue).contains("Select a file to preview"))
                if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared() {
                    #expect(controller.numberOfPreviewItems(in: panel) == 0)
                }
            } else {
                #expect(fields.contains(entry.name))
                #expect(fields.contains { $0.contains(snapshot.branch) && $0.contains("Modified") })
                #expect(quickLook.isEnabled)
            }
        }
    }

    @Test(arguments: [false, true], ["pane", "refresh"])
    func revealRechecksPaneAndRequestAfterActivationBeforeFinderDispatch(_ secondary: Bool, _ change: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            if !secondary { window.openCompanion(.home) }
            fixture.openScope(window, companion: secondary, scope: try fixture.scope())
            let search = try fixture.pane(window, companion: secondary)
            try await fixture.finish(search, values: [fixture.folder.appendingPathComponent("one.txt")])
            search.resultsView.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            fixture.retainWork(window)
            search.activate = {
                if change == "pane" { window.secondaryIsActive = !secondary }
                else { window.refreshActivePane(nil) }
            }
            search.revealSelection()
            fixture.retainWork(window)
            #expect(fixture.finderCalls.isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func volumeChangesInvalidateScopesWithoutAssumingLogicalPathsDescribePhysicalMounts(_ secondary: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            let scope = try fixture.scope()
            fixture.openScope(window, companion: secondary, scope: scope)
            let search = try fixture.pane(window, companion: secondary)
            let source = try #require(fixture.sources.last)
            await source.waitUntilStarted()
            let task = try #require(search.queryTask)
            window.releaseVolume(URL(fileURLWithPath: "/unrelated-logical-volume", isDirectory: true))
            #expect(task.isCancelled && source.stops == 1 && source.observers == 0)
            #expect(search.resultsView.statusField.stringValue.contains("Refresh to revalidate"))
            #expect(search.location == scope && search.state.result == nil)
            #expect((secondary ? window.companion?.route : window.history.location) == .scopedTag(scope))
        }
    }

    @Test func homeTransferredIntoCompanionRestoresOnlyWithExplicitPresence() async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            window.openCompanion(.scopedTag(try fixture.scope()))
            fixture.retainWork(window)
            window.swapPanes(nil)
            fixture.retainWork(window)
            #expect(window.history.location == .scopedTag(try fixture.scope()))
            #expect(window.companion?.route == .home)
            let saved = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(window.saved))
            #expect(saved.companionIsHome == true)
            let restored = fixture.window(saved: saved)
            #expect(restored.companion?.route == .home)
            let legacy = fixture.window(saved: SavedTab(path: nil, options: BrowseOptions(), icons: false, companionOptions: BrowseOptions()))
            #expect(legacy.companion == nil)
        }
    }

    @Test(arguments: [false, true])
    func explicitAddressNavigationLeavesScopeAndCancelsItsOwner(_ secondary: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            fixture.openScope(window, companion: secondary, scope: try fixture.scope())
            let source = try #require(fixture.sources.last)
            await source.waitUntilStarted()
            let search = try fixture.pane(window, companion: secondary)
            let task = try #require(search.queryTask)
            #expect(!window.validateMenuItem(NSMenuItem(title: "Up", action: #selector(ExplorerWindow.goUp(_:)), keyEquivalent: "")))
            #expect(!window.validateMenuItem(NSMenuItem(title: "Search", action: #selector(ExplorerWindow.focusSearch(_:)), keyEquivalent: "")))
            let address = secondary ? try #require(window.companion).address : window.address
            address.navigate?(fixture.folder)
            fixture.retainWork(window)
            if secondary { await window.companion?.task?.value } else { await window.listingTask?.value }
            #expect(task.isCancelled && source.stops == 1 && source.observers == 0)
            #expect(search.state.phase == .idle || search.state.result == nil)
            #expect(window.commandLocation == fixture.folder && !window.commandBrowser.isSuspended)
            #expect(address.current == fixture.folder && address.scopedTag == nil)
        }
    }

    @Test(arguments: ["replace", "close"])
    func companionRemovalStopsWorkAndPreventsRefreshThroughRetainedCallbacks(_ change: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            fixture.openScope(window, companion: true, scope: try fixture.scope())
            let pane = try #require(window.companion)
            let task = try #require(pane.scopedTagSearch.queryTask)
            let source = try #require(fixture.sources.last)
            await source.waitUntilStarted()
            if change == "replace" { window.openCompanion(.home) } else { window.toggleDualPane(nil) }
            #expect(pane.isClosed && task.isCancelled && source.stops == 1 && source.observers == 0)
            let count = fixture.sources.count
            pane.refresh()
            pane.scopedTagSearch.refreshSearch()
            pane.activate?()
            source.emitLate()
            #expect(fixture.sources.count == count)
            #expect(pane.scopedTagSearch.state.phase == .idle)
        }
    }

    @Test(arguments: [false, true])
    func scopedEntryClearsColumnHistoryAndSettingsCannotReviveFolderSurface(_ secondary: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            fixture.defaults.set("columns", forKey: "defaultViewMode")
            let child = fixture.folder.appendingPathComponent("Child", isDirectory: true)
            try FileManager.default.createDirectory(at: child, withIntermediateDirectories: false)
            let window = fixture.window()
            await fixture.folderPanes(window)
            window.secondaryIsActive = secondary
            if secondary { window.companion?.navigate(fixture.folder); await window.companion?.task?.value }
            window.commandBrowser.viewMode = .columns
            if secondary { window.companion?.navigate(child); await window.companion?.task?.value }
            else { window.navigate(child); await window.listingTask?.value }
            let browser = window.commandBrowser
            #expect(browser.children.contains { $0 is FileBrowser })
            let picker = window.makeLayoutPicker()
            fixture.retainWork(window)
            fixture.retainWork(window)
            let scope = try fixture.scope()
            if secondary { window.companion?.navigate(.scopedTag(scope)) } else { window.navigate(.scopedTag(scope)) }
            fixture.retainWork(window)
            #expect(!browser.children.contains { $0 is FileBrowser })
            picker.choose?("gallery")
            picker.resize?(128)
            #expect(browser.viewMode == .columns)
            browser.viewMode = .gallery
            browser.iconSize = 96
            browser.refreshLabels(application: fixture.application)
            window.locationsChanged()
            fixture.application.recordRecent(fixture.folder.appendingPathComponent("one.txt"))
            #expect(browser.isSuspended && browser.view.isHidden && browser.entries.isEmpty && browser.selected.isEmpty)
            #expect(!browser.showingHome)
            #expect((secondary ? window.companion?.route : window.history.location) == .scopedTag(scope))
        }
    }

    @Test(arguments: [false, true])
    func directFileHandlersKeyboardCallbacksClipboardAndDropsAreInert(_ secondary: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            await fixture.folderPanes(window)
            window.secondaryIsActive = secondary
            let entry = try #require(window.commandSelection.first)
            let oldRename = window.commandBrowser.table.rename
            let oldPreview = window.commandBrowser.table.preview
            let oldSpring = window.commandBrowser.springOpen
            let oldDrop = window.commandBrowser.receiveDrop
            let oldIdentity = window.commandIdentity
            fixture.retainWork(window)
            let scope = try fixture.scope()
            if secondary { window.companion?.navigate(.scopedTag(scope)) } else { window.navigate(.scopedTag(scope)) }
            fixture.retainWork(window)
            let clipboard = NSPasteboard.general.changeCount
            let commands: [Selector] = [
                #selector(ExplorerWindow.renameItem(_:)), #selector(ExplorerWindow.batchRenameItems(_:)),
                #selector(ExplorerWindow.editTags(_:)), #selector(ExplorerWindow.toggleTag(_:)),
                #selector(ExplorerWindow.trashItems(_:)), #selector(ExplorerWindow.newFile(_:)), #selector(ExplorerWindow.newFolder(_:)),
                #selector(ExplorerWindow.duplicateItems(_:)), #selector(ExplorerWindow.compressItems(_:)), #selector(ExplorerWindow.extractArchive(_:)),
                #selector(ExplorerWindow.copy(_:)), #selector(ExplorerWindow.cut(_:)), #selector(ExplorerWindow.copyPath(_:)),
                #selector(ExplorerWindow.paste(_:)), #selector(ExplorerWindow.movePastedItems(_:)), #selector(ExplorerWindow.shareItems(_:)),
                #selector(ExplorerWindow.openSelection(_:)), #selector(ExplorerWindow.openWith(_:)), #selector(ExplorerWindow.openInApplication(_:)),
                #selector(ExplorerWindow.showProperties(_:)), #selector(ExplorerWindow.calculateChecksum(_:)),
                #selector(ExplorerWindow.openTerminal(_:)), #selector(ExplorerWindow.openInTerminalApp(_:)),
                #selector(ExplorerWindow.quickLook(_:)), #selector(ExplorerWindow.revealInFinder(_:)),
                #selector(ExplorerWindow.openFolderInPane(_:)), #selector(ExplorerWindow.openFolderTab(_:)), #selector(ExplorerWindow.showPackageContents(_:)),
                #selector(ExplorerWindow.chooseLayout(_:)), #selector(ExplorerWindow.showLayoutPicker(_:)), #selector(ExplorerWindow.showGallery(_:)),
                #selector(ExplorerWindow.filterTag(_:))
            ]
            for action in commands {
                let item = NSMenuItem(title: "Captured command", action: action, keyEquivalent: "")
                #expect(!window.validateMenuItem(item))
                _ = window.perform(action, with: item)
            }
            oldRename?(); oldPreview?(); oldSpring?(fixture.otherFolder)
            #expect(oldDrop?([entry.url], fixture.otherFolder, [], .copy) == false)
            #expect(window.sidebar.receiveDrop?([entry.url], fixture.otherFolder, [], .copy) == false)
            #expect(!fixture.application.dropFiles([entry.url], into: window, folder: fixture.otherFolder, modifiers: [], sourceMask: .copy))
            window.transfer([entry.url], to: fixture.otherFolder, mode: .move)
            window.open(entry)
            #expect(!window.isCurrentCommand(oldIdentity))
            #expect(window.commandSelection.isEmpty && !fixture.application.isOperating)
            #expect(fixture.application.records.isEmpty && fixture.application.cutPasteboardChange == nil)
            #expect(NSPasteboard.general.changeCount == clipboard)
            #expect(window.window?.attachedSheet == nil)
            #expect(FileManager.default.fileExists(atPath: entry.url.path))
            #expect((secondary ? window.companion?.route : window.history.location) == .scopedTag(scope))
        }
    }

    @Test(arguments: [false, true], ["rename", "batch", "tags", "newFile", "newFolder", "trash", "openWith"])
    func deferredSheetsCannotDispatchAfterTheirCapturedPaneEntersScope(_ secondary: Bool, _ command: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            await fixture.folderPanes(window)
            window.secondaryIsActive = secondary
            if command == "batch" { window.commandBrowser.select(urls: window.commandBrowser.entries.map(\.url)) }
            var completion: (@MainActor (NSApplication.ModalResponse) -> Void)?
            let picker = fixture.applicationPicker(window)
            window.fileCommandSheet = { alert, _, done in
                if let field = alert.accessoryView as? NSTextField { field.stringValue = "must-not-dispatch.txt" }
                completion = done
            }
            let identity = window.commandIdentity
            switch command {
            case "rename": window.renameItem(nil)
            case "batch": window.batchRenameItems(nil)
            case "tags":
                window.editTags(nil)
                await window.drainTagPreparation()
            case "newFile": window.newFile(nil)
            case "newFolder": window.newFolder(nil)
            case "trash": window.trashItems(nil)
            default: window.openWith(nil)
            }
            if command == "openWith" {
                #expect(picker.pickerCalls == 1)
                try #require(picker.hasPendingCompletion)
            }
            else { _ = try #require(completion) }
            fixture.retainWork(window)
            let scope = try fixture.scope()
            if secondary { window.companion?.navigate(.scopedTag(scope)) } else { window.navigate(.scopedTag(scope)) }
            fixture.retainWork(window)
            #expect(!window.isCurrentCommand(identity))
            completion?(.alertFirstButtonReturn)
            if command == "openWith" { try picker.choose(application: picker.application) }
            #expect(picker.launches.isEmpty && picker.defaults.isEmpty && !picker.hasPendingCompletion)
            #expect(!fixture.application.isOperating && fixture.application.records.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: fixture.folder.appendingPathComponent("must-not-dispatch.txt").path))
            #expect(!FileManager.default.fileExists(atPath: fixture.otherFolder.appendingPathComponent("must-not-dispatch.txt").path))
        }
    }

    @Test(arguments: [false, true], ["empty", "file", "folder", "multiple"])
    func terminalLaunchUsesCapturedFolderWithoutRecordingRecent(_ secondary: Bool, _ selection: String) async throws {
        for failed in [false, true] {
            try await withScopedNavigationFixture { fixture in
                let window = fixture.window()
                await fixture.folderPanes(window)
                window.secondaryIsActive = secondary
                let commandFolder = try #require(window.commandLocation)
                let folder: URL
                switch selection {
                case "empty":
                    window.commandBrowser.select(urls: [])
                    folder = commandFolder
                case "folder":
                    let entries = try fixture.pickerSelection(window, types: ["public.folder"], directory: true)
                    folder = entries[0].url
                    #expect(entries[0].canBrowse)
                case "multiple":
                    _ = try fixture.pickerSelection(window, types: ["public.folder", "public.folder"], directory: true)
                    folder = commandFolder
                default:
                    folder = secondary ? fixture.folder : fixture.otherFolder
                    let url = folder.appendingPathComponent("one.txt")
                    let entry = FileEntry(url: url, id: url.path, name: url.lastPathComponent, isDirectory: false,
                        isPackage: false, isSymbolicLink: false, isPlaceholder: false, size: 1,
                        modified: .distantPast, created: .distantPast, kind: "Fixture file",
                        typeIdentifier: "public.plain-text", tags: [])
                    window.commandBrowser.display([entry], directory: commandFolder)
                    window.commandBrowser.select(urls: [url])
                    #expect(!entry.canBrowse)
                    #expect(folder != commandFolder && folder == entry.url.deletingLastPathComponent())
                }
                fixture.application.recordRecent(fixture.root.appendingPathComponent("existing-recent.txt"))
                let recent = fixture.application.recent
                let picker = fixture.applicationPicker(window)
                let nativeWindow = try #require(window.window)
                let item = NSMenuItem(title: "Captured terminal", action: nil, keyEquivalent: "")
                item.representedObject = picker.application
                window.openInTerminalApp(item)
                #expect(picker.launches.count == 1 && picker.pickerCalls == 0 && picker.defaults.isEmpty)
                let launch = try #require(picker.launches.first)
                #expect(launch.urls == [folder] && launch.application == picker.application)
                window.commandBrowser.select(urls: [])
                let error = NSError(domain: "TerminalDispatchFixture", code: 1)
                try picker.finishLaunch(failed ? error : nil)
                #expect(picker.errorSheets.count == (failed ? 1 : 0) && picker.errorAppModals.isEmpty)
                if failed {
                    let sheet = try #require(picker.errorSheets.first)
                    #expect(sheet.error === error && sheet.window === nativeWindow)
                }
                #expect(picker.launches.count == 1 && !picker.hasPendingCompletion)
                #expect(fixture.application.recent == recent && fixture.application.records.isEmpty)
            }
        }
    }

    @Test(arguments: [false, true], ["folder", "home", "scope", "pane", "window", "paneClose"])
    func admittedTerminalCompletionKeepsOriginalLiveWindow(_ secondary: Bool, _ change: String) async throws {
        for failed in [false, true] {
            try await withScopedNavigationFixture { fixture in
                let window = fixture.window()
                await fixture.folderPanes(window)
                window.secondaryIsActive = secondary
                let folder = try #require(window.commandLocation)
                let nativeWindow = try #require(window.window)
                fixture.application.recordRecent(fixture.root.appendingPathComponent("existing-recent.txt"))
                let recent = fixture.application.recent
                let picker = fixture.applicationPicker(window)
                let item = NSMenuItem(title: "Captured terminal", action: nil, keyEquivalent: "")
                item.representedObject = picker.application
                window.openInTerminalApp(item)
                #expect(picker.launches.count == 1)
                let launch = try #require(picker.launches.first)
                #expect(launch.urls == [folder] && launch.application == picker.application)
                window.fileApplicationErrorSheet = { _, _ in Issue.record("Terminal error must use the sheet sink captured before dispatch") }
                window.fileApplicationErrorAppModal = { _ in Issue.record("Terminal error must use the modal sink captured before dispatch") }
                try await fixture.changeLiveApplicationContext(window, secondary: secondary, change: change)
                var otherPicker: ApplicationPickerDispatchProbe?
                if change == "window" {
                    let other = try #require(fixture.application.controllers.last)
                    #expect(other !== window)
                    otherPicker = fixture.applicationPicker(other)
                }
                window.commandBrowser.select(urls: [])
                let error = NSError(domain: "TerminalDispatchFixture", code: 2)
                try picker.finishLaunch(failed ? error : nil)
                #expect(picker.errorSheets.count == (failed ? 1 : 0) && picker.errorAppModals.isEmpty)
                if failed {
                    let sheet = try #require(picker.errorSheets.first)
                    #expect(sheet.error === error && sheet.window === nativeWindow)
                }
                #expect(nativeWindow.attachedSheet == nil)
                if let otherPicker {
                    #expect(otherPicker.errorSheets.isEmpty && otherPicker.errorAppModals.isEmpty)
                    #expect(otherPicker.launches.isEmpty && otherPicker.pickerCalls == 0 && otherPicker.defaults.isEmpty)
                    #expect(!otherPicker.hasPendingCompletion)
                }
                #expect(picker.launches.count == 1 && picker.pickerCalls == 0 && picker.defaults.isEmpty)
                #expect(picker.launches.first?.urls == [folder] && picker.launches.first?.application == picker.application)
                #expect(fixture.application.recent == recent && fixture.application.records.isEmpty)
                #expect(!picker.hasPendingCompletion)
            }
        }
    }

    @Test(arguments: [false, true], [false, true])
    func admittedTerminalCompletionAfterWholeWindowClose(_ secondary: Bool, _ failed: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            await fixture.folderPanes(window)
            window.secondaryIsActive = secondary
            let folder = try #require(window.commandLocation)
            let nativeWindow = try #require(window.window)
            fixture.application.recordRecent(fixture.root.appendingPathComponent("existing-recent.txt"))
            let recent = fixture.application.recent
            let picker = fixture.applicationPicker(window)
            let item = NSMenuItem(title: "Captured terminal", action: nil, keyEquivalent: "")
            item.representedObject = picker.application
            window.openInTerminalApp(item)
            #expect(picker.launches.count == 1)
            let launch = try #require(picker.launches.first)
            #expect(launch.urls == [folder] && launch.application == picker.application)
            window.fileApplicationErrorSheet = { _, _ in Issue.record("Closed terminal owner must use the captured sinks") }
            window.fileApplicationErrorAppModal = { _ in Issue.record("Closed terminal owner must use the captured sinks") }
            let other = fixture.window()
            let otherPicker = fixture.applicationPicker(other)
            fixture.retainWork(window)
            window.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            window.close()
            #expect(window.isClosed && !other.isClosed && fixture.application.active === other)
            let error = NSError(domain: "TerminalDispatchFixture", code: 3)
            try picker.finishLaunch(failed ? error : nil)
            #expect(picker.errorSheets.isEmpty && picker.errorAppModals.count == (failed ? 1 : 0))
            if failed { #expect(picker.errorAppModals.first === error) }
            #expect(nativeWindow.attachedSheet == nil && other.window?.attachedSheet == nil)
            #expect(otherPicker.errorSheets.isEmpty && otherPicker.errorAppModals.isEmpty)
            #expect(picker.launches.count == 1 && picker.pickerCalls == 0 && picker.defaults.isEmpty)
            #expect(otherPicker.launches.isEmpty && otherPicker.pickerCalls == 0 && otherPicker.defaults.isEmpty)
            #expect(fixture.application.recent == recent && fixture.application.records.isEmpty)
            #expect(!picker.hasPendingCompletion && !otherPicker.hasPendingCompletion)
        }
    }

    @Test(arguments: [false, true], ["home", "scope", "closed"])
    func terminalDirectHandlersRejectMissingFolderAndVirtualOrClosedOwners(_ secondary: Bool, _ context: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            await fixture.folderPanes(window)
            window.secondaryIsActive = secondary
            let picker = fixture.applicationPicker(window)
            if context == "closed" {
                fixture.retainWork(window)
                window.windowWillClose(Notification(name: NSWindow.willCloseNotification))
                window.close()
                #expect(window.isClosed)
            } else {
                try await fixture.changePickerContext(window, secondary: secondary, change: context)
                if context == "home" { #expect(window.commandLocation == nil && window.commandSelection.isEmpty) }
                else { #expect(!window.fileCommandsAllowed) }
            }
            let recent = fixture.application.recent
            let item = NSMenuItem(title: "Captured terminal", action: nil, keyEquivalent: "")
            item.representedObject = picker.application
            window.openInTerminalApp(item)
            window.openTerminalApplication(picker.application)
            #expect(picker.launches.isEmpty && picker.pickerCalls == 0 && picker.defaults.isEmpty)
            #expect(picker.errorSheets.isEmpty && picker.errorAppModals.isEmpty && !picker.hasPendingCompletion)
            #expect(fixture.application.recent == recent && fixture.application.records.isEmpty)
        }
    }

    @Test(arguments: [false, true])
    func applicationPickerOffLaunchesCapturedSelectionOnce(_ secondary: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            await fixture.folderPanes(window)
            window.secondaryIsActive = secondary
            let entries = try fixture.pickerSelection(window, types: ["public.plain-text", "public.plain-text"])
            let picker = fixture.applicationPicker(window)
            window.openWith(nil)
            let checkbox = try #require(picker.checkbox)
            #expect(picker.pickerCalls == 1 && picker.parent === window.window)
            #expect(checkbox.title == "Always use this application for \(entries[0].kind) files")
            #expect(checkbox.isEnabled && checkbox.state == .off)
            window.commandBrowser.select(urls: [])
            try picker.choose(application: picker.application)
            #expect(picker.launches.count == 1 && picker.defaults.isEmpty)
            let launch = try #require(picker.launches.first)
            #expect(launch.urls == entries.map(\.url) && launch.application == picker.application)
            #expect(fixture.application.recent.isEmpty)
            try picker.finishLaunch()
            #expect(fixture.application.recent == Array(entries.map(\.url).reversed()))
            #expect(picker.launches.count == 1 && !picker.hasPendingCompletion)
        }
    }

    @Test(arguments: [false, true], ["cancel", "missingApplication"])
    func applicationPickerCancellationAndMissingApplicationDispatchNothing(_ secondary: Bool, _ result: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            await fixture.folderPanes(window)
            window.secondaryIsActive = secondary
            let picker = fixture.applicationPicker(window)
            window.openWith(nil)
            #expect(picker.pickerCalls == 1)
            let checkbox = try #require(picker.checkbox)
            #expect(checkbox.isEnabled && checkbox.state == .off)
            checkbox.state = .on
            try picker.choose(result == "cancel" ? .cancel : .OK,
                application: result == "cancel" ? picker.application : nil)
            #expect(picker.launches.isEmpty && picker.defaults.isEmpty && !picker.hasPendingCompletion)
            #expect(fixture.application.recent.isEmpty && fixture.application.records.isEmpty)
        }
    }

    @Test(arguments: [false, true], ["folder", "home", "scope", "pane", "close", "replace"])
    func staleApplicationPickerChoiceDispatchesNeitherLaunchNorDefault(_ secondary: Bool, _ change: String) async throws {
        for alwaysOn in [false, true] {
            try await withScopedNavigationFixture { fixture in
                let window = fixture.window()
                await fixture.folderPanes(window)
                window.secondaryIsActive = secondary
                let picker = fixture.applicationPicker(window)
                window.openWith(nil)
                let checkbox = try #require(picker.checkbox)
                #expect(checkbox.isEnabled && checkbox.state == .off)
                checkbox.state = alwaysOn ? .on : .off
                let identity = window.commandIdentity
                try await fixture.changePickerContext(window, secondary: secondary, change: change)
                #expect(!window.isCurrentCommand(identity))
                try picker.choose(application: picker.application)
                #expect(picker.pickerCalls == 1 && picker.launches.isEmpty && picker.defaults.isEmpty)
                #expect(!picker.hasPendingCompletion && fixture.application.recent.isEmpty)
            }
        }
    }

    @Test(arguments: [false, true], ["success", "defaultError", "launchError"])
    func applicationPickerAlwaysWaitsForDefaultOutcome(_ secondary: Bool, _ outcome: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            await fixture.folderPanes(window)
            window.secondaryIsActive = secondary
            let entries = try fixture.pickerSelection(window, types: ["public.plain-text", "public.plain-text"])
            let picker = fixture.applicationPicker(window, nativeErrorSheet: true)
            window.openWith(nil)
            let checkbox = try #require(picker.checkbox)
            #expect(checkbox.isEnabled && checkbox.state == .off)
            checkbox.state = .on
            try picker.choose(application: picker.application)
            #expect(picker.defaults.count == 1 && picker.launches.isEmpty)
            let setDefault = try #require(picker.defaults.first)
            #expect(setDefault.application == picker.application && setDefault.file == entries[0].url)
            #expect(fixture.application.recent.isEmpty && window.window?.attachedSheet == nil)
            let error = NSError(domain: "ApplicationPickerFixture", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Fixture application dispatch failed"])
            try picker.finishDefault(outcome == "defaultError" ? error : nil)
            if outcome == "defaultError" {
                #expect(picker.launches.isEmpty && fixture.application.recent.isEmpty)
            } else {
                #expect(picker.launches.count == 1)
                let launch = try #require(picker.launches.first)
                #expect(launch.urls == entries.map(\.url) && launch.application == picker.application)
                try picker.finishLaunch(outcome == "launchError" ? error : nil)
                #expect(fixture.application.recent == (outcome == "success" ? Array(entries.map(\.url).reversed()) : []))
            }
            if outcome == "success" { #expect(window.window?.attachedSheet == nil) }
            else {
                let sheet = try #require(window.window?.attachedSheet)
                #expect(Self.textFields(in: sheet.contentView!).map(\.stringValue).contains(error.localizedDescription))
                window.window?.endSheet(sheet, returnCode: .cancel)
            }
            #expect(picker.errorAppModals.isEmpty)
            #expect(picker.pickerCalls == 1 && picker.defaults.count == 1 && !picker.hasPendingCompletion)
        }
    }

    @Test(arguments: [false, true], ["folder", "home", "scope", "pane", "close", "replace"])
    func admittedDefaultChangeCannotLaunchAfterContextChanges(_ secondary: Bool, _ change: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            await fixture.folderPanes(window)
            window.secondaryIsActive = secondary
            let capturedURLs = window.commandSelection.map(\.url)
            let picker = fixture.applicationPicker(window)
            window.openWith(nil)
            let checkbox = try #require(picker.checkbox)
            #expect(checkbox.isEnabled && checkbox.state == .off)
            checkbox.state = .on
            try picker.choose(application: picker.application)
            #expect(picker.defaults.count == 1 && picker.launches.isEmpty)
            let setDefault = try #require(picker.defaults.first)
            #expect(setDefault.application == picker.application && setDefault.file == capturedURLs[0])
            let identity = window.commandIdentity
            try await fixture.changePickerContext(window, secondary: secondary, change: change)
            #expect(!window.isCurrentCommand(identity))
            try picker.finishDefault()
            #expect(picker.defaults.count == 1 && picker.launches.isEmpty && !picker.hasPendingCompletion)
            #expect(fixture.application.recent.isEmpty)
        }
    }

    @Test(arguments: [false, true], ["folder", "home", "scope", "pane", "window", "paneClose"])
    func admittedApplicationErrorsStayOnOriginalLiveWindow(_ secondary: Bool, _ change: String) async throws {
        for setDefault in [false, true] {
            try await withScopedNavigationFixture { fixture in
                let window = fixture.window()
                await fixture.folderPanes(window)
                window.secondaryIsActive = secondary
                let picker = fixture.applicationPicker(window)
                let nativeWindow = try #require(window.window)
                window.openWith(nil)
                if setDefault {
                    window.fileApplicationErrorSheet = { _, _ in Issue.record("Default error must use the sink captured before the picker") }
                    window.fileApplicationErrorAppModal = { _ in Issue.record("Default error must use the sink captured before the picker") }
                }
                let checkbox = try #require(picker.checkbox)
                checkbox.state = setDefault ? .on : .off
                try picker.choose(application: picker.application)
                if !setDefault {
                    window.fileApplicationErrorSheet = { _, _ in Issue.record("Launch error must use the sink captured before dispatch") }
                    window.fileApplicationErrorAppModal = { _ in Issue.record("Launch error must use the sink captured before dispatch") }
                }
                #expect(picker.defaults.count == (setDefault ? 1 : 0))
                #expect(picker.launches.count == (setDefault ? 0 : 1))
                try await fixture.changeLiveApplicationContext(window, secondary: secondary, change: change)
                let error = NSError(domain: "ApplicationPickerFixture", code: 2)
                if setDefault { try picker.finishDefault(error) }
                else { try picker.finishLaunch(error) }
                #expect(picker.errorSheets.count == 1 && picker.errorAppModals.isEmpty)
                let sheet = try #require(picker.errorSheets.first)
                #expect(sheet.error === error && sheet.window === nativeWindow)
                #expect(picker.parent === nativeWindow && nativeWindow.attachedSheet == nil)
                #expect(fixture.application.recent.isEmpty && !picker.hasPendingCompletion)
            }
        }
    }

    @Test(arguments: [false, true], ["launchError", "defaultError", "defaultSuccess", "launchSuccess"])
    func admittedApplicationCompletionAfterWholeWindowClose(_ secondary: Bool, _ outcome: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            await fixture.folderPanes(window)
            window.secondaryIsActive = secondary
            let urls = window.commandSelection.map(\.url)
            let nativeWindow = try #require(window.window)
            let picker = fixture.applicationPicker(window)
            window.openWith(nil)
            let checkbox = try #require(picker.checkbox)
            let setDefault = outcome.hasPrefix("default")
            checkbox.state = setDefault ? .on : .off
            try picker.choose(application: picker.application)
            #expect(picker.defaults.count == (setDefault ? 1 : 0))
            #expect(picker.launches.count == (setDefault ? 0 : 1))
            let other = fixture.window()
            let otherPicker = fixture.applicationPicker(other)
            fixture.retainWork(window)
            window.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            window.close()
            #expect(window.isClosed && !other.isClosed && fixture.application.active === other)
            let error = NSError(domain: "ApplicationPickerFixture", code: 3)
            let failed = outcome.hasSuffix("Error")
            if setDefault { try picker.finishDefault(failed ? error : nil) }
            else { try picker.finishLaunch(failed ? error : nil) }
            #expect(picker.errorSheets.isEmpty && picker.errorAppModals.count == (failed ? 1 : 0))
            if failed { #expect(picker.errorAppModals.first === error) }
            #expect(nativeWindow.attachedSheet == nil && other.window?.attachedSheet == nil)
            #expect(otherPicker.errorSheets.isEmpty && otherPicker.errorAppModals.isEmpty)
            #expect(picker.launches.count == (setDefault ? 0 : 1))
            #expect(fixture.application.recent == (outcome == "launchSuccess" ? Array(urls.reversed()) : []))
            #expect(!picker.hasPendingCompletion && !otherPicker.hasPendingCompletion)
        }
    }

    @Test(arguments: [false, true], ["folder", "home", "scope", "pane", "window", "paneClose"])
    func admittedApplicationLaunchSuccessKeepsRecentAfterContextChange(_ secondary: Bool, _ change: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            await fixture.folderPanes(window)
            window.secondaryIsActive = secondary
            let urls = window.commandSelection.map(\.url)
            let picker = fixture.applicationPicker(window)
            window.openWith(nil)
            try picker.choose(application: picker.application)
            #expect(picker.launches.count == 1 && picker.defaults.isEmpty)
            try await fixture.changeLiveApplicationContext(window, secondary: secondary, change: change)
            try picker.finishLaunch()
            #expect(fixture.application.recent == Array(urls.reversed()))
            #expect(picker.errorSheets.isEmpty && picker.errorAppModals.isEmpty)
            #expect(!picker.hasPendingCompletion)
        }
    }

    @Test(arguments: ["nilOwnerWithWindow", "nilOwnerWithoutWindow", "liveOwnerWithoutWindow"])
    func applicationErrorRouterReportsMissingOrigin(_ origin: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            let picker = fixture.applicationPicker(window)
            let nativeWindow = try #require(window.window)
            let error = NSError(domain: "ApplicationPickerFixture", code: 4)
            ExplorerWindow.routeFileApplicationError(error,
                owner: origin == "liveOwnerWithoutWindow" ? window : nil,
                capturedWindow: origin == "nilOwnerWithWindow" ? nativeWindow : nil,
                sheet: window.fileApplicationErrorSheet, appModal: window.fileApplicationErrorAppModal)
            #expect(picker.errorSheets.isEmpty && picker.errorAppModals.count == 1)
            #expect(picker.errorAppModals.first === error && nativeWindow.attachedSheet == nil)
            #expect(!picker.hasPendingCompletion)
        }
    }

    @Test(arguments: [false, true], ["directory", "mixedTypes"])
    func applicationPickerDisabledAlwaysRemainsOffAndLaunchesNormally(_ secondary: Bool, _ selection: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            await fixture.folderPanes(window)
            window.secondaryIsActive = secondary
            let entries = try fixture.pickerSelection(window,
                types: selection == "directory" ? ["public.folder"] : ["public.plain-text", "public.png"],
                directory: selection == "directory")
            let picker = fixture.applicationPicker(window)
            window.openWith(nil)
            let checkbox = try #require(picker.checkbox)
            #expect(checkbox.title == "Always use this application for \(entries[0].kind) files")
            #expect(!checkbox.isEnabled && checkbox.state == .off)
            try picker.choose(application: picker.application)
            #expect(picker.pickerCalls == 1 && picker.defaults.isEmpty && picker.launches.count == 1)
            let launch = try #require(picker.launches.first)
            #expect(launch.urls == entries.map(\.url) && launch.application == picker.application)
            try picker.finishLaunch()
            #expect(!picker.hasPendingCompletion)
        }
    }

    @Test func swappingScopesMovesDescriptorsAndCreatesFreshOwnersInBothPanes() async throws {
        try await withScopedNavigationFixture { fixture in
            let first = try fixture.scope()
            let second = try fixture.scope("Other", roots: [fixture.otherFolder])
            let window = fixture.window(saved: SavedTab(path: nil, options: BrowseOptions(), icons: false, companionOptions: BrowseOptions(), scopedTag: first, companionScopedTag: second))
            let pane = try #require(window.companion)
            let oldPrimary = try #require(window.scopedTagSearch.queryOwner)
            let oldSecondary = try #require(pane.scopedTagSearch.queryOwner)
            let oldTasks = [window.scopedTagSearch.queryTask, pane.scopedTagSearch.queryTask].compactMap { $0 }
            let oldSources = fixture.sources
            for source in oldSources { await source.waitUntilStarted() }
            fixture.retainWork(window)
            window.swapPanes(nil)
            fixture.retainWork(window)
            #expect(window.history.location == .scopedTag(second) && pane.route == .scopedTag(first))
            #expect(window.scopedTagSearch.queryOwner !== oldSecondary && pane.scopedTagSearch.queryOwner !== oldPrimary)
            let allCancelled = oldTasks.allSatisfy { $0.isCancelled }
            #expect(allCancelled)
            #expect(oldSources.allSatisfy { $0.stops == 1 && $0.observers == 0 })
            #expect(window.saved.scopedTag == second && window.saved.companionScopedTag == first)
            #expect(window.saved.path == nil && window.saved.companionPath == nil)
        }
    }

    @Test func duplicateAndReopenRestoreDescriptorsWithIndependentOwners() async throws {
        try await withScopedNavigationFixture { fixture in
            let scope = try fixture.scope()
            let other = try fixture.scope("Other", roots: [fixture.otherFolder])
            let original = fixture.window(saved: SavedTab(path: nil, options: BrowseOptions(), icons: false, companionOptions: BrowseOptions(), scopedTag: scope, companionScopedTag: other))
            fixture.application.duplicate(original)
            let duplicate = try #require(fixture.application.controllers.last)
            #expect(duplicate !== original)
            #expect(duplicate.saved.scopedTag == scope && duplicate.saved.companionScopedTag == other)
            #expect(duplicate.scopedTagSearch.queryOwner !== original.scopedTagSearch.queryOwner)
            #expect(duplicate.companion?.scopedTagSearch.queryOwner !== original.companion?.scopedTagSearch.queryOwner)
            let task = try #require(duplicate.scopedTagSearch.queryTask)
            duplicate.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            duplicate.window?.delegate = nil; duplicate.close()
            #expect(task.isCancelled)
            fixture.application.reopenTab(nil)
            let reopened = try #require(fixture.application.controllers.last)
            #expect(reopened !== duplicate)
            #expect(reopened.saved.scopedTag == scope && reopened.saved.companionScopedTag == other)
            #expect(reopened.scopedTagSearch.state.phase == .loading)
            #expect(reopened.scopedTagSearch.state.selectedURLs.isEmpty)
        }
    }

    @Test func tabToPaneTransferPreservesScopeAndStopsTheClosedTabOwner() async throws {
        try await withScopedNavigationFixture { fixture in
            let scope = try fixture.scope()
            let source = fixture.window(saved: SavedTab(path: nil, options: BrowseOptions(), icons: false, scopedTag: scope))
            let target = fixture.window()
            let sourceOwner = try #require(source.scopedTagSearch.queryOwner)
            let task = try #require(source.scopedTagSearch.queryTask)
            let bounds = target.paneSplit.view.bounds
            let point = target.paneSplit.view.convert(NSPoint(x: bounds.maxX - 1, y: bounds.midY), to: nil)
            let screen = try #require(target.window).convertPoint(toScreen: point)
            target.acceptTabInPane(source, at: screen)
            #expect(target.history.location == .home)
            #expect(target.companion?.route == .scopedTag(scope))
            #expect(target.companion?.scopedTagSearch.queryOwner !== sourceOwner)
            #expect(source.isClosed && task.isCancelled)
            #expect(source.scopedTagSearch.state.phase == .idle)
        }
    }

    @Test(arguments: ["primary", "companion", "both"])
    func validScopedSessionRestoresVisibleSelectedWindowsThroughQueryDelivery(_ scopedPanes: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let a = UUID(), b = UUID()
            let groups = [a, b, a, b]
            let selected = [true, false, false, true]
            let active = [true, false, false, false]
            let primaryScopes = try groups.indices.map { try fixture.scope("Work \($0)") }
            let companionScopes = try groups.indices.map { try fixture.scope("Other \($0)", roots: [fixture.otherFolder]) }
            fixture.metadata.state.withLock { $0.names = (primaryScopes + companionScopes).map(\.tag) }
            let tabs = groups.indices.map { index in
                SavedTab(path: scopedPanes == "companion" ? fixture.folder.path : nil,
                         options: BrowseOptions(), icons: false, group: groups[index],
                         companionPath: scopedPanes == "primary" ? fixture.otherFolder.path : nil,
                         companionOptions: BrowseOptions(), isSelected: selected[index], isActive: active[index],
                         isMiniaturized: false, scopedTag: scopedPanes == "companion" ? nil : primaryScopes[index],
                         companionScopedTag: scopedPanes == "primary" ? nil : companionScopes[index])
            }
            let decoded = try JSONDecoder().decode([SavedTab].self, from: JSONEncoder().encode(tabs))
            let application = fixture.application
            application.restoreSession(decoded)
            let controllers = application.controllers
            try #require(controllers.count == tabs.count)

            @MainActor func expectSelectedWindowsVisible() throws {
                #expect(application.controllers.map(\.id) == controllers.map(\.id))
                #expect(controllers.map(\.group) == groups)
                #expect(application.selectedTabs[a] == controllers[0].id)
                #expect(application.selectedTabs[b] == controllers[3].id)
                #expect(application.activeTabID == controllers[0].id)
                for (index, controller) in controllers.enumerated() {
                    let window = try #require(controller.window)
                    #expect(window.isVisible == selected[index])
                    #expect(!window.isMiniaturized && !controller.isClosed)
                    #expect(window.delegate === controller)
                }
                let saved = application.sessionTabs(keyWindow: nil, mainWindow: nil)
                #expect(saved.map(\.group) == groups.map(Optional.some))
                #expect(saved.map(\.isSelected) == selected.map(Optional.some))
                #expect(saved.map(\.isActive) == active.map(Optional.some))
                #expect(saved.map(\.scopedTag) == tabs.map(\.scopedTag))
                #expect(saved.map(\.companionScopedTag) == tabs.map(\.companionScopedTag))
            }

            try expectSelectedWindowsVisible()
            for controller in controllers {
                await controller.listingTask?.value
                await controller.companion?.task?.value
                fixture.retainWork(controller)
                try expectSelectedWindowsVisible()
            }

            let searches = controllers.flatMap { controller in
                [controller.scopedTagSearch, controller.companion?.scopedTagSearch]
                    .compactMap { $0 }.filter { $0.location != nil }
            }
            let owners = try searches.map { try #require($0.queryOwner) }
            #expect(searches.count == controllers.count * (scopedPanes == "both" ? 2 : 1))
            #expect(Set(owners.map(ObjectIdentifier.init)).count == searches.count)
            #expect(fixture.owners.count == searches.count && fixture.sources.count == searches.count)
            for source in fixture.sources { await source.waitUntilStarted() }
            #expect(searches.allSatisfy { $0.state.phase == .loading && $0.state.result == nil })

            @MainActor func expectRestoredRoutesAndTitles() throws {
                let saved = application.sessionTabs(keyWindow: nil, mainWindow: nil)
                #expect(saved.map(\.path) == tabs.map(\.path))
                #expect(saved.map(\.companionPath) == tabs.map(\.companionPath))
                for (index, controller) in controllers.enumerated() {
                    let pane = try #require(controller.companion)
                    let primary = tabs[index].scopedTag
                    let companion = tabs[index].companionScopedTag
                    #expect(controller.history.location == (primary.map { .scopedTag($0) } ?? .folder(fixture.folder)))
                    #expect(pane.route == (companion.map { .scopedTag($0) } ?? .folder(fixture.otherFolder)))
                    #expect(controller.address.scopedTag == primary && pane.address.scopedTag == companion)
                    for (scope, address, search, browser) in [
                        (primary, controller.address, controller.scopedTagSearch, controller.browser),
                        (companion, pane.address, pane.scopedTagSearch, pane.browser)
                    ] {
                        if let scope {
                            #expect(address.current == nil && address.folderTasks.isEmpty)
                            #expect(Self.textFields(in: address).map(\.stringValue).contains(scope.title))
                            #expect(!Self.buttons(in: address).contains { $0.title == "Home" })
                            #expect(!search.view.isHiddenOrHasHiddenAncestor && search.view.window === controller.window)
                            #expect(browser.isSuspended && browser.view.isHidden && !browser.showingHome)
                        }
                    }
                    let title = (primary?.title ?? fixture.folder.lastPathComponent)
                        + (companion.map { " | " + $0.title } ?? "")
                    #expect(controller.window?.title == title && title != "Home")
                    let tabButtons = Self.buttons(in: controller.headerTabs)
                        .filter { $0.action == NSSelectorFromString("selectTab:") }.sorted { $0.tag < $1.tag }
                    let groupWindows = controllers.filter { $0.group == controller.group }
                    #expect(tabButtons.map { $0.accessibilityLabel() } == groupWindows.map { $0.window?.title })
                    #expect(tabButtons.allSatisfy { !$0.title.isEmpty && $0.title != "Home" })
                    #expect(controller.restorationNotice.isHidden)
                }
            }

            try expectRestoredRoutesAndTitles()
            for (index, search) in searches.enumerated() {
                let owner = owners[index]
                let sourceIndex = try #require(fixture.owners.firstIndex { $0 === owner })
                let source = fixture.sources[sourceIndex]
                let scope = try #require(search.location)
                let delivery = try #require(search.deliveryTask)
                #expect(source.starts == 1 && source.roots == scope.roots)
                let match = try #require(scope.roots.first).appendingPathComponent("one.txt")
                let barrier = ScopedNavigationBarrier()
                fixture.barriers.append(barrier)
                fixture.metadata.state.withLock { $0.tagBarrier = barrier }
                source.values = [match]
                source.emit()
                await barrier.waitUntilReached()
                #expect(search.state.phase == .loading && search.state.result == nil)
                try expectSelectedWindowsVisible()
                try expectRestoredRoutesAndTitles()
                await barrier.release()
                await delivery.value
                let result = try #require(search.state.result)
                #expect(search.state.phase == .finished(result) && result.urls == [match])
                #expect(search.resultsView.state.result == result && search.resultsView.table.numberOfRows == 1)
                for (otherIndex, otherSearch) in searches.enumerated() {
                    #expect(otherSearch.queryOwner === owners[otherIndex])
                    if otherIndex > index { #expect(otherSearch.state.phase == .loading && otherSearch.state.result == nil) }
                }
                try expectSelectedWindowsVisible()
                try expectRestoredRoutesAndTitles()
            }
            #expect(fixture.pickerCompletions.isEmpty && fixture.finderCalls.isEmpty)
        }
    }

    @Test(arguments: ["scopedTag", "companionScopedTag"])
    func malformedSessionFallsBackOnlyForTheAffectedRouteAndRetainsOtherTabs(_ key: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let scope = try fixture.scope()
            let valid = SavedTab(path: nil, options: BrowseOptions(), icons: false, companionOptions: BrowseOptions(), scopedTag: scope, companionScopedTag: scope)
            var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(valid)) as? [String: Any])
            object[key] = ["tag": "Work", "rootPaths": [fixture.folder.path, "relative"]]
            object["path"] = fixture.folder.path
            object["companionPath"] = fixture.otherFolder.path
            let malformed = try JSONDecoder().decode(SavedTab.self, from: JSONSerialization.data(withJSONObject: object))
            fixture.application.restoreSession([malformed, SavedTab(path: nil, options: BrowseOptions(), icons: true)])
            #expect(fixture.application.controllers.count == 2)
            let restored = fixture.application.controllers[0]
            if key == "scopedTag" {
                #expect(restored.history.location == .home)
                #expect(restored.companion?.route == .scopedTag(scope))
            } else {
                #expect(restored.history.location == .scopedTag(scope))
                #expect(restored.companion == nil)
            }
            #expect(fixture.sources.count == 1)
            #expect(!restored.restorationNotice.isHidden && restored.restorationNotice.stringValue.contains("could not be restored"))
            #expect(fixture.application.controllers[1].history.location == .home)
        }
    }

    @Test(arguments: [false, true], ["cancel", "replace", "navigate", "close"])
    func cancellationStopsOwnerReturnedTaskDeliveryAndLateMetadata(_ secondary: Bool, _ change: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            let barrier = ScopedNavigationBarrier()
            fixture.barriers.append(barrier)
            fixture.metadata.state.withLock { $0.tagBarrier = barrier }
            let scope = try fixture.scope()
            fixture.openScope(window, companion: secondary, scope: scope)
            let search = try fixture.pane(window, companion: secondary)
            let source = try #require(fixture.sources.last)
            let owner = try #require(search.queryOwner)
            let returned = try #require(search.queryTask)
            let delivery = try #require(search.deliveryTask)
            let request = try #require(search.state.request)
            source.values = [fixture.folder.appendingPathComponent("not-materialized.txt")]
            await source.waitUntilStarted()
            source.emit()
            await barrier.waitUntilReached()
            let metadataWork = try #require(owner.pendingMetadataWork)
            switch change {
            case "cancel": search.cancelSearch()
            case "replace":
                if secondary { window.companion?.navigate(.scopedTag(try fixture.scope("Other"))) }
                else { window.navigate(.scopedTag(try fixture.scope("Other"))) }
            case "navigate":
                if secondary { window.companion?.navigate(.home) } else { window.showHome() }
            default: window.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            }
            #expect(returned.isCancelled && delivery.isCancelled)
            #expect(source.stops == 1 && source.observers == 0)
            #expect(search.queryOwner !== owner)
            source.emitLate()
            await barrier.release()
            _ = await returned.result
            await delivery.value
            await metadataWork.value
            #expect(search.state.request?.id != request.id || search.state.phase == .cancelled)
            #expect(search.state.result == nil && search.state.selectedURLs.isEmpty)
            #expect(search.resultsView.table.numberOfRows == 0)
        }
    }

    @Test(arguments: [false, true])
    func replacementAndStopInvalidateFinishedResultsAndSelection(_ secondary: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            fixture.openScope(window, companion: secondary, scope: try fixture.scope())
            let search = try fixture.pane(window, companion: secondary)
            try await fixture.finish(search, values: [fixture.folder.appendingPathComponent("one.txt")])
            search.resultsView.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            let request = try #require(search.state.request)
            let owner = search.queryOwner
            let task = try #require(search.queryTask)
            fixture.retainWork(window)
            search.refreshSearch()
            fixture.retainWork(window)
            #expect(task.isCancelled && search.queryOwner !== owner)
            #expect(search.state.request?.id != request.id && search.state.result == nil)
            search.resultsView.selectionChanged?(request, [fixture.folder.appendingPathComponent("one.txt")])
            #expect(search.state.selectedURLs.isEmpty)
            search.stop()
            #expect(search.state.phase == .idle && search.state.request == nil)
            #expect(search.state.result == nil && search.resultsView.table.numberOfRows == 0)
            search.revealSelection()
            #expect(fixture.finderCalls.isEmpty)
        }
    }

    @Test(arguments: [false, true], [false, true])
    func finishedCoveragePreservesExactQueryCountsAndExclusions(_ secondary: Bool, _ excluded: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            fixture.openScope(window, companion: secondary, scope: try fixture.scope())
            let search = try fixture.pane(window, companion: secondary)
            let matching = fixture.folder.appendingPathComponent("match.txt")
            var values: [URL?] = [matching, matching]
            if excluded {
                let special: [(String, TagMetadataReadPolicy.Location)] = [
                    ("ubiquitous", .init(isDirectory: false, isLocalVolume: true, isUbiquitous: true, isSymbolicLink: false)),
                    ("remote", .init(isDirectory: false, isLocalVolume: false, isUbiquitous: false, isSymbolicLink: false)),
                    ("symlink", .init(isDirectory: false, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: true)),
                    ("unknown", .init(isDirectory: false, isLocalVolume: nil, isUbiquitous: false, isSymbolicLink: false))
                ]
                for (name, location) in special {
                    let url = fixture.folder.appendingPathComponent(name)
                    fixture.metadata.state.withLock { $0.locations[url.path] = location }
                    values.append(url)
                }
                let failed = fixture.folder.appendingPathComponent("failed")
                _ = fixture.metadata.state.withLock { $0.failedTags.insert(failed.path) }
                values += [nil, URL(string: "https://example.invalid/item"), fixture.otherFolder.appendingPathComponent("outside"), failed]
            }
            try await fixture.finish(search, values: values)
            let result = try #require(search.state.result)
            #expect(result.completion == .finishedGathering)
            #expect(result.coverage == (excluded ? .partialIndexedCandidates : .indexedCandidates))
            #expect(result.snapshotResultCount == values.count && result.duplicateURLCount == 1)
            #expect(result.candidateMetadataReadCount == (excluded ? 6 : 1))
            #expect(result.unreadSnapshotCandidateCount == 0 && result.urls == [matching])
            #expect(search.resultsView.state.result == result)
            let detail = try #require(search.resultsView.coverageField.toolTip)
            #expect(detail.contains("Inspected candidates: \(result.candidateMetadataReadCount)."))
            if excluded {
                #expect(result.exclusions.count == 8)
                #expect(result.exclusions.values.allSatisfy { $0 == 1 })
                #expect(search.resultsView.statusField.stringValue == "Search finished with excluded items.")
            } else { #expect(result.exclusions.isEmpty) }
        }
    }

    @Test(arguments: [false, true])
    func candidateInspectionCapIsFiveThousandAndRetainsPartialCounts(_ secondary: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            fixture.openScope(window, companion: secondary, scope: try fixture.scope())
            let search = try fixture.pane(window, companion: secondary)
            let urls = (0..<5_001).map { fixture.folder.appendingPathComponent("candidate-\($0)") }
            try await fixture.finish(search, values: urls)
            let result = try #require(search.state.result)
            #expect(result.completion == .candidateLimitReached && result.coverage == .partialIndexedCandidates)
            #expect(result.candidateMetadataReadCount == 5_000 && result.unreadSnapshotCandidateCount == 1)
            #expect(result.snapshotResultCount == 5_001 && result.urls.count == 5_000)
            #expect(!result.snapshotExtent.isTruncated)
            #expect(result.snapshotExtent.unretainedUniqueCandidateCount == 0)
            #expect(search.resultsView.state.result == result)
            #expect(search.resultsView.statusField.stringValue.contains("Some indexed items were not checked"))
        }
    }

    @Test(arguments: [false, true], [false, true])
    func rawSnapshotCapKeepsOnlyPrefixBeforeCandidateInspection(_ secondary: Bool, _ noMatches: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            fixture.openScope(window, companion: secondary, scope: try fixture.scope())
            let search = try fixture.pane(window, companion: secondary)
            let retained = (0..<10_000).map { fixture.folder.appendingPathComponent("candidate-\($0)") }
            // A tail URL sorts before the prefix, but must never enter candidate policy reads.
            let tail = fixture.folder.appendingPathComponent("aaa-outside-prefix")
            if noMatches { fixture.metadata.state.withLock { $0.names = ["Other"] } }
            try await fixture.finish(search, values: Array(retained.reversed()) + [tail, tail])
            let result = try #require(search.state.result)
            #expect(fixture.sources.last?.snapshotLimits == [10_000])
            #expect(result.snapshotExtent.availableRawCount == 10_002)
            #expect(result.snapshotExtent.retainedCount == 10_000 && result.snapshotExtent.isTruncated)
            #expect(result.snapshotExtent.unretainedUniqueCandidateCount == nil)
            #expect(result.snapshotResultCount == 10_000 && result.duplicateURLCount == 0)
            #expect(result.candidateMetadataReadCount == 5_000 && result.unreadSnapshotCandidateCount == 5_000)
            #expect(result.completion == .candidateLimitReached && result.coverage == .partialIndexedCandidates)
            let checked = Array(retained.sorted { $0.absoluteString < $1.absoluteString }.prefix(5_000))
            #expect(result.urls == (noMatches ? [] : checked))
            fixture.metadata.state.withLock {
                #expect($0.tagReads == checked)
                #expect($0.reads == [fixture.folder] + checked)
                #expect($0.physicalReads == [fixture.folder] + checked)
                #expect(!$0.reads.contains(tail) && !$0.tagReads.contains(tail))
            }
            #expect(search.resultsView.coverageField.stringValue.contains("Partial results."))
            #expect(search.resultsView.coverageField.stringValue.contains("beyond the retained snapshot: unknown"))
            #expect(!search.resultsView.statusField.stringValue.contains("Search finished."))
            if noMatches {
                #expect(search.resultsView.statusField.stringValue.contains("No matches among the indexed items checked."))
            }
        }
    }

    @Test(arguments: [false, true], ["nil", "duplicates", "noMatches"])
    func sparseTruncatedProgressWaitsForFinishAndKeepsUnknownTail(_ secondary: Bool, _ prefix: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            fixture.openScope(window, companion: secondary, scope: try fixture.scope())
            let search = try fixture.pane(window, companion: secondary)
            let source = try #require(fixture.sources.last)
            let match = fixture.folder.appendingPathComponent("retained")
            let tail = fixture.folder.appendingPathComponent("aaa-tail")
            let hasCandidate = prefix != "nil"
            if prefix == "noMatches" { fixture.metadata.state.withLock { $0.names = ["Other"] } }
            source.values = Array(repeating: hasCandidate ? match : nil, count: 9_999) + [nil, tail]
            await source.waitUntilStarted()
            source.emit(.gatheringProgress)
            #expect(search.state.phase == .loading && source.stops == 0)
            fixture.metadata.state.withLock {
                #expect($0.reads == [fixture.folder] && $0.physicalReads == [fixture.folder])
                #expect($0.tagReads.isEmpty)
            }
            source.emit(.finishedGathering)
            await search.deliveryTask?.value
            let result = try #require(search.state.result)
            #expect(source.snapshotLimits == [10_000, 10_000])
            #expect(result.completion == .finishedGathering && result.coverage == .partialIndexedCandidates)
            #expect(result.snapshotExtent.availableRawCount == 10_001 && result.snapshotExtent.retainedCount == 10_000)
            #expect(result.snapshotExtent.unretainedUniqueCandidateCount == nil)
            #expect(result.snapshotResultCount == 10_000 && result.unreadSnapshotCandidateCount == 0)
            #expect(result.candidateMetadataReadCount == (hasCandidate ? 1 : 0))
            #expect(result.duplicateURLCount == (hasCandidate ? 9_998 : 0))
            #expect(result.exclusions[.missingResultURL] == (hasCandidate ? 1 : 10_000))
            #expect(result.urls == (prefix == "duplicates" ? [match] : []))
            fixture.metadata.state.withLock {
                #expect($0.tagReads == (hasCandidate ? [match] : []))
                #expect(!$0.reads.contains(tail) && !$0.physicalReads.contains(tail))
            }
            #expect(search.resultsView.statusField.stringValue.hasPrefix("Search snapshot limit reached."))
            #expect(search.resultsView.coverageField.stringValue.contains("Partial results."))
            #expect(search.resultsView.coverageField.stringValue.contains("beyond the retained snapshot: unknown"))
            if result.urls.isEmpty {
                #expect(search.resultsView.statusField.stringValue.contains("No matches among the indexed items checked."))
            }
        }
    }

    @Test(arguments: [false, true], ["empty", "noMatches", "startFailure"])
    func emptyNoMatchesAndProviderFailureStayExplicitVirtualStates(_ secondary: Bool, _ outcome: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            let scope = try fixture.scope()
            fixture.openScope(window, companion: secondary, scope: scope)
            let search = try fixture.pane(window, companion: secondary)
            let source = try #require(fixture.sources.last)
            if outcome == "startFailure" {
                source.startsSuccessfully = false
                await search.deliveryTask?.value
                if case .failed = search.state.phase {} else { Issue.record("Expected provider failure") }
                #expect(source.stops == 1 && source.observers == 0)
            } else {
                fixture.metadata.state.withLock { $0.names = ["work"] }
                try await fixture.finish(search, values: outcome == "empty" ? [] : [fixture.folder.appendingPathComponent("case-sensitive")])
                #expect(search.state.result?.urls.isEmpty == true)
                #expect(search.resultsView.statusField.stringValue.contains("No matches among the indexed items checked"))
            }
            #expect((secondary ? window.companion?.route : window.history.location) == .scopedTag(scope))
            #expect(window.commandLocation == nil && !window.commandBrowser.showingHome)
        }
    }

    @Test(arguments: [false, true], ["local", "physical"])
    func refreshRevalidatesRestoredPhysicalScopeWithoutBroadeningOnRejection(_ secondary: Bool, _ rejection: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let scope = try fixture.scope()
            let saved = SavedTab(path: nil, options: BrowseOptions(), icons: false,
                companionOptions: secondary ? BrowseOptions() : nil,
                scopedTag: secondary ? nil : scope, companionScopedTag: secondary ? scope : nil)
            let window = fixture.window(saved: saved)
            window.secondaryIsActive = secondary
            let search = try fixture.pane(window, companion: secondary)
            try await fixture.finish(search, values: [])
            let priorReads = fixture.metadata.state.withLock { $0.reads.count }
            let priorPhysical = fixture.metadata.state.withLock { $0.physicalReads.count }
            fixture.metadata.state.withLock {
                if rejection == "local" { $0.locations[fixture.folder.path] = .init(isDirectory: true, isLocalVolume: false, isUbiquitous: false, isSymbolicLink: false) }
                else { $0.physicalFailures.insert(fixture.folder.path) }
            }
            fixture.retainWork(window)
            window.refreshActivePane(nil)
            fixture.retainWork(window)
            await search.deliveryTask?.value
            if case .failed = search.state.phase {} else { Issue.record("Expected rejected root policy") }
            let newReads = fixture.metadata.state.withLock { $0.reads.count }
            let newPhysical = fixture.metadata.state.withLock { $0.physicalReads.count }
            #expect(newReads > priorReads)
            if rejection == "physical" { #expect(newPhysical > priorPhysical) }
            #expect(search.resultsView.statusField.stringValue.contains(fixture.folder.path))
            #expect(fixture.sources.last?.starts == 0)
            #expect(search.location == scope && search.state.result == nil)
            #expect((secondary ? window.companion?.route : window.history.location) == .scopedTag(scope))
            #expect(window.commandLocation == nil && window.commandBrowser.isSuspended)
        }
    }

    @Test(arguments: [false, true])
    func volumeRemovalCancelsAndExplainsTheRetainedVirtualScope(_ secondary: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            let scope = try fixture.scope()
            fixture.openScope(window, companion: secondary, scope: scope)
            let search = try fixture.pane(window, companion: secondary)
            let source = try #require(fixture.sources.last)
            await source.waitUntilStarted()
            let task = try #require(search.queryTask)
            window.volumeRemoved(fixture.root)
            #expect(task.isCancelled && source.observers == 0 && source.stops == 1)
            #expect(search.state.result == nil)
            #expect(search.resultsView.statusField.stringValue.contains("volume is unavailable"))
            #expect((secondary ? window.companion?.route : window.history.location) == .scopedTag(scope))
            fixture.retainWork(window)
            search.refreshSearch()
            fixture.retainWork(window)
            #expect(search.state.phase == .loading)
            #expect(search.location == scope)
        }
    }

    @Test(arguments: [false, true])
    func explicitPickerKeepsExactTagAndInitiatingPane(_ secondary: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            if secondary { window.openCompanion(.home); window.secondaryIsActive = true }
            let primary = window.history
            window.findTagInFolders(" Work ")
            #expect(fixture.sources.isEmpty)
            let completion = try #require(fixture.pickerCompletions.last)
            window.secondaryIsActive.toggle()
            completion([fixture.otherFolder, fixture.folder, fixture.folder])
            let search = try fixture.pane(window, companion: secondary)
            let scope = try fixture.scope(roots: [fixture.folder, fixture.otherFolder])
            #expect(search.location == scope)
            #expect(search.state.request?.tag == " Work ")
            #expect(search.state.request?.roots == scope.roots)
            if secondary { #expect(window.history == primary) }
            else { #expect(window.history.location == .scopedTag(scope)) }
            #expect(fixture.sources.count == 1)
        }
    }

    @Test(arguments: [false, true])
    func pickerCancellationIsInert(_ secondary: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            if secondary { window.openCompanion(.home); window.secondaryIsActive = true }
            let history = window.history
            let companionHistory = window.companion?.history
            let identity = window.commandIdentity
            window.findTagInFolders(" Work ")
            let completion = try #require(fixture.pickerCompletions.last)
            completion(nil)
            #expect(window.history == history && window.companion?.history == companionHistory)
            #expect(window.commandIdentity == identity && fixture.sources.isEmpty)
        }
    }

    @Test(arguments: [false, true], ["navigate", "replace", "close"])
    func stalePickerCannotNavigateEitherPane(_ secondary: Bool, _ change: String) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            if secondary { window.openCompanion(.home); window.secondaryIsActive = true }
            window.findTagInFolders(" Work ")
            let completion = try #require(fixture.pickerCompletions.last)
            switch change {
            case "navigate":
                if secondary { window.companion?.navigate(.home) } else { window.showHome() }
            case "replace":
                if secondary { window.openCompanion(.home) } else { window.navigate(.scopedTag(try fixture.scope("Other"))) }
            default: window.windowWillClose(Notification(name: NSWindow.willCloseNotification))
            }
            let count = fixture.sources.count
            let primary = window.history
            let companion = window.companion?.history
            completion([fixture.folder])
            #expect(fixture.sources.count == count)
            #expect(window.history == primary && window.companion?.history == companion)
        }
    }

    @Test(arguments: [false, true])
    func bothPaneHistoryMenusRefreshAndHomeKeepVirtualDescriptors(_ secondary: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            if secondary { window.openCompanion(.home) }
            let scope = try fixture.scope()
            fixture.openScope(window, companion: secondary, scope: scope)
            let search = try fixture.pane(window, companion: secondary)
            let oldID = search.state.request?.id
            fixture.retainWork(window)
            window.refreshActivePane(nil)
            fixture.retainWork(window)
            #expect(search.state.request?.id != oldID)
            #expect(search.location == scope)
            let address = secondary ? try #require(window.companion).address : window.address
            #expect(address.current == nil && address.scopedTag == scope)
            #expect(address.folderTasks.isEmpty)
            window.goBack(nil)
            #expect((secondary ? window.companion?.route : window.history.location) == .home)
            let menu = address.historyMenu(in: .forward)
            #expect(menu.items.first?.title == scope.title)
            #expect(menu.items.first?.toolTip == scope.scopeDescription)
            if let item = menu.items.first { NSApp.sendAction(item.action!, to: item.target, from: item) }
            #expect((secondary ? window.companion?.route : window.history.location) == .scopedTag(scope))
            let companionRoute = window.companion?.route
            window.goHome(nil)
            #expect(window.history.location == .home)
            if secondary { #expect(window.companion?.route == companionRoute) }
        }
    }

    @Test(arguments: [false, true])
    func suppliedURLsRenderWithoutFolderEntriesAndRevealOnlyOneCurrentURL(_ secondary: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            let scope = try fixture.scope(roots: [fixture.folder, fixture.otherFolder])
            fixture.openScope(window, companion: secondary, scope: scope)
            let search = try fixture.pane(window, companion: secondary)
            let urls = [fixture.folder.appendingPathComponent("not-materialized.txt"), fixture.otherFolder.appendingPathComponent("not-materialized.txt")]
            try await fixture.finish(search, values: urls)
            #expect(search.state.result?.urls == urls.sorted { $0.absoluteString < $1.absoluteString })
            #expect(window.commandBrowser.entries.isEmpty && window.commandSelection.isEmpty)
            #expect(window.commandLocation == nil && window.commandBrowser.isSuspended)
            #expect(!window.commandBrowser.showingHome)
            #expect(search.resultsView.tagField.stringValue == "Tag:  Work ")
            #expect(search.resultsView.rootsField.stringValue.contains(fixture.otherFolder.path))
            #expect(window.window?.title.contains(scope.title) == true)
            fixture.application.refreshTabHeaders()
            #expect(Self.buttons(in: window.headerTabs).compactMap(\.toolTip).contains { $0.contains(scope.scopeDescription) })
            search.resultsView.table.selectAll(nil)
            search.revealSelection()
            #expect(fixture.finderCalls.isEmpty)
            search.resultsView.table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            let selected = try #require(search.state.selectedURLs.first)
            search.revealSelection()
            #expect(fixture.finderCalls == [[selected]])
            let oldSelection = try #require(search.state.request)
            fixture.retainWork(window)
            search.refreshSearch()
            fixture.retainWork(window)
            search.resultsView.selectionChanged?(oldSelection, [selected])
            search.revealSelection()
            #expect(fixture.finderCalls == [[selected]])
            #expect(search.state.selectedURLs.isEmpty)
            #expect(!FileManager.default.fileExists(atPath: urls[0].path))
        }
    }

    @Test(arguments: [false, true])
    func scopedEntrySuspendsListingsWatchersAddressGitAndOldPreviewSelection(_ secondary: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            await fixture.folderPanes(window)
            window.secondaryIsActive = secondary
            let oldEntry = try #require(window.commandSelection.first)
            window.filePreview.updateSelection([oldEntry])
            let oldPrimaryCallback = window.watcherInstallation?.callback
            let oldCompanionCallback = window.companion?.watcherInstallation?.callback
            let oldOpen = window.commandBrowser.open
            let scope = try fixture.scope()
            if secondary { window.companion?.navigate(.scopedTag(scope)) }
            else { window.navigate(.scopedTag(scope)) }
            await oldPrimaryCallback?().value
            await oldCompanionCallback?().value
            #expect(window.commandBrowser.entries.isEmpty && window.commandSelection.isEmpty)
            #expect(window.commandBrowser.isSuspended && !window.commandBrowser.showingHome)
            if secondary {
                #expect(window.companion?.watcherInstallation == nil)
                #expect(window.companion?.address.folderTasks.isEmpty == true)
            } else {
                #expect(window.watcherInstallation == nil && window.gitTask == nil)
                #expect(window.address.folderTasks.isEmpty)
            }
            oldOpen?(oldEntry)
            window.filePreview.onShowProperties?(oldEntry.url)
            #expect(window.window?.attachedSheet == nil)
            let fields = Self.textFields(in: window.filePreview.view).map(\.stringValue)
            #expect(fields.contains("Select a file to preview"))
            #expect(!fields.contains(oldEntry.name))
            if QLPreviewPanel.sharedPreviewPanelExists(), let panel = QLPreviewPanel.shared() {
                #expect(window.numberOfPreviewItems(in: panel) == 0)
            }
            #expect((secondary ? window.companion?.route : window.history.location) == .scopedTag(scope))
        }
    }

    @Test(arguments: [false, true])
    func ordinaryTagClickFiltersOnlyAnExistingFolderAndIsDisabledOnScope(_ secondary: Bool) async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            await fixture.folderPanes(window)
            window.secondaryIsActive = secondary
            let folder = window.commandLocation
            window.sidebar.filterTag?(" Work ")
            if secondary { await window.companion?.task?.value } else { await window.listingTask?.value }
            #expect(window.commandLocation == folder && window.commandOptions.tag == " Work ")
            #expect(fixture.sources.isEmpty)
            fixture.retainWork(window)
            let scope = try fixture.scope()
            if secondary { window.companion?.navigate(.scopedTag(scope)) } else { window.navigate(.scopedTag(scope)) }
            fixture.retainWork(window)
            let request = try fixture.pane(window, companion: secondary).state.request
            let options = window.commandOptions
            window.sidebar.filterTag?("Other")
            #expect(window.commandOptions == options)
            #expect(try fixture.pane(window, companion: secondary).state.request == request)
            let row = try #require((0..<window.sidebar.outline.numberOfRows).first { (window.sidebar.outline.item(atRow: $0) as? FolderNode)?.tag?.name == " Work " })
            let node = try #require(window.sidebar.outline.item(atRow: row))
            #expect(!window.sidebar.outlineView(window.sidebar.outline, shouldSelectItem: node))
            #expect(window.sidebar.selectedTag == " Work ")
            #expect(!window.validateMenuItem(NSMenuItem(title: "Tag", action: #selector(ExplorerWindow.filterTag(_:)), keyEquivalent: "")))
        }
    }

    @Test func namedTagContextCallbackStartsTheInjectedPicker() async throws {
        try await withScopedNavigationFixture { fixture in
            let window = fixture.window()
            window.sidebar.findTagInFolders?(" Work ")
            #expect(fixture.pickerCompletions.count == 1 && fixture.sources.isEmpty)
            fixture.pickerCompletions[0]([fixture.folder])
            let expectedScope = try fixture.scope()
            #expect(window.history.location == .scopedTag(expectedScope))
        }
    }

    private static func imageViews(in view: NSView) -> [NSImageView] {
        (view as? NSImageView).map { [$0] } ?? view.subviews.flatMap { imageViews(in: $0) }
    }

    private static func textFields(in view: NSView) -> [NSTextField] {
        (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap { textFields(in: $0) }
    }

    private static func buttons(in view: NSView) -> [NSButton] {
        (view as? NSButton).map { [$0] } ?? view.subviews.flatMap { buttons(in: $0) }
    }

    @Test func fixtureDoesNotRetainClosedPreexistingWindow() async throws {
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

        weak var preexistingWindow: NSWindow?
        let fixture = try autoreleasepool {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 20, height: 20),
                styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            preexistingWindow = window
            try #require(nativeApplication.windows.contains { $0 === window })
            #expect(!window.isVisible)
            return try ScopedNavigationFixture()
        }
        withExtendedLifetime(fixture) {
            let preexistingReleased = preexistingWindow == nil
            #expect(preexistingReleased,
                "The navigation fixture must not retain a closed preexisting window until cleanup.")
        }
        await fixture.cleanup()
    }
}
}
