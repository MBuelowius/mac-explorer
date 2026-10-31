import AppKit
import Darwin
import Synchronization
import Testing
@testable import ExplorerCore
@testable import MacExplorer

private actor RetainedTagBarrier {
    private var arrived = false
    private var released = false
    private var arrival: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func pause() async {
        arrived = true
        arrival?.resume(); arrival = nil
        if !released { await withCheckedContinuation { releaseWaiter = $0 } }
    }
    func wait() async {
        if !arrived { await withCheckedContinuation { arrival = $0 } }
    }
    func release() {
        released = true
        releaseWaiter?.resume(); releaseWaiter = nil
    }
}

private final class RetainedTagMemory: Sendable {
    struct State: Sendable {
        var raw: [URL: FileTags.RawAttribute] = [:]
        var descriptors: [Int32: URL] = [:]
        var nextFD: Int32 = 10
        var writes: [URL] = []
        var preparations = 0
        var pauseMutation = false
        var pausePreparation = false
    }
    let state = Mutex(State())
    let mutation = RetainedTagBarrier()
    let preparation = RetainedTagBarrier()

    var engine: TagMutationEngine {
        let status = TagMutationIO.Status(identity: .init(device: 1, inode: 10, type: UInt16(S_IFREG),
            birthSeconds: 1, birthNanoseconds: 0, generation: 1), links: 1)
        return TagMutationEngine(policy: TagMetadataReadPolicy(location: { _ in
            if self.state.withLock({ $0.pauseMutation }) { await self.mutation.pause() }
            return .init(isDirectory: true, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: false)
        }, physicalURL: { $0 }, tagNames: { _ in
            Issue.record("Tag actions must use descriptor preparation")
            throw TagMutationFailure.unavailableMetadata
        }), io: TagMutationIO(open: { url in
            self.state.withLock { state in
                let fd = state.nextFD
                state.nextFD += 1
                state.descriptors[fd] = url
                return fd
            }
        }, close: { fd in self.state.withLock { _ = $0.descriptors.removeValue(forKey: fd) } },
        status: { _ in status }, pathStatus: { _ in status }, read: { fd in
            self.state.withLock { $0.raw[$0.descriptors[fd]!] ?? .absent }
        }, write: { fd, _, raw in
            self.state.withLock { state in
                let url = state.descriptors[fd]!
                state.raw[url] = raw
                state.writes.append(url)
            }
        }), recognizedRoots: [])
    }

    func strings(_ url: URL) throws -> [String] {
        guard case .present(let data) = state.withLock({ $0.raw[url] ?? .absent }) else { return [] }
        return try #require(PropertyListSerialization.propertyList(from: data, format: nil) as? [String])
    }

    func seed(_ url: URL) throws {
        let raw = FileTags.RawAttribute.present(try PropertyListSerialization.data(
            fromPropertyList: ["Retained\n4", "Keep\n2"], format: .binary, options: 0))
        state.withLock { $0.raw[url] = raw }
    }
}

@MainActor
private final class ListingCancellationFixture {
    let root: URL
    private let container: URL
    let defaults: UserDefaults
    let application: ExplorerApp
    let reader = ControlledWidthListing()
    let tags = RetainedTagMemory()
    private(set) var reads = 0
    private let suite: String
    private let previousDelegate: (any NSApplicationDelegate)?
    private let preferences: [(String, Any?)]
    var controller: ExplorerWindow?
    var pane: CompanionPane?
    var tasks: [Task<Void, Never>] = []
    var errors = 0

    init(primary: Bool, restoring: Bool = false) throws {
        suite = "ListingCancellation-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        container = try AppKitWindowTests.temporaryRoot(suite)
        root = container.appendingPathComponent("watched", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        let isolated: [String: Any] = [
            "tabs": Data(), "favorites": [String](), "recent": [String](), "recentFolders": [String](),
            "tagNames": [String](), "tagColors": [String: Int](),
            "home.widgets.hidden": ["Cloud Drives", "Locations", "Devices and Drives", "Recent Files"],
            "home.widgets.order": [String](), "sidebar.sections.hidden": ["Useful Locations", "Cloud Drives", "Locations", "Tags"],
            "sidebar.sections.order": [String](), "adaptiveLayout": false, "adaptiveFolderLayouts": [String: Bool](),
            "rememberFolderLayout": false, "folderLayouts": [String: [String: Any]](), "folderBackgrounds": [String: Data](),
            "alwaysOpenDualPane": false, "showPreviewPane": false, "defaultViewMode": "details"
        ]
        previousDelegate = NSApplication.shared.delegate
        preferences = isolated.keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        for (key, value) in isolated {
            UserDefaults.standard.set(value, forKey: key)
            defaults.set(value, forKey: key)
        }
        let tags = tags
        let engine = tags.engine
        application = ExplorerApp(operations: FileOperations(journal: container.appendingPathComponent("operations.json"), tagEngine: engine),
            tagEngine: engine, prepareTagEdit: { urls, roots, exclusions in
                tags.state.withLock { $0.preparations += 1 }
                let scope = try await engine.captureScope(roots: roots, excludedRoots: exclusions)
                var snapshots: [FileTags.Snapshot] = []
                for url in urls { snapshots.append(try await engine.snapshot(url, in: scope)) }
                if tags.state.withLock({ $0.pausePreparation }) { await tags.preparation.pause() }
                return TagEditSession(scope: scope, snapshots: snapshots)
            })
        NSApp.delegate = application
        let queryFactory: ScopedTagSearchController.QueryFactory = {
            TagMetadataQuery(source: UnavailableWidthTagSource(), policy: TagMetadataReadPolicy(
                location: { _ in .init(isDirectory: true, isLocalVolume: true, isUbiquitous: false, isSymbolicLink: false) },
                physicalURL: { $0 }, tagNames: { _ in [] }))
        }
        let saved = restoring ? SavedTab(path: root.appendingPathComponent("pending").path, options: BrowseOptions(), icons: false) : nil
        let controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, gitReader: { _ in nil },
            commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) },
            standardLocations: { [] }, scopedTagQueryFactory: queryFactory, readDirectory: operation)
        self.controller = controller
        controller.window?.isReleasedWhenClosed = false
        controller.address.readFolders = { _, _ in [] }
        controller.fileCommandSheet = { [weak self] _, _, completion in
            self?.errors += 1
            completion(.alertFirstButtonReturn)
        }
        application.controllers = [controller]
        if !primary {
            controller.openCompanion(.home, readDirectory: operation)
            let pane = try #require(controller.companion)
            self.pane = pane
            pane.address.readFolders = { _, _ in [] }
            pane.reportError = { [weak self] _ in self?.errors += 1 }
        }
        controller.secondaryIsActive = !primary
    }

    private var operation: DirectoryReadOperation {
        let reader = reader
        return { [weak self] url, options, receive in
            await MainActor.run { self?.reads += 1 }
            try await reader.operation(url, options, receive)
        }
    }

    var browser: FileBrowser { pane?.browser ?? controller!.browser }
    var address: AddressBar { pane?.address ?? controller!.address }
    var history: NavigationHistory { pane?.history ?? controller!.history }
    var options: BrowseOptions { pane?.options ?? controller!.options }
    var watcher: (location: URL, generation: UUID, callback: @MainActor () -> Task<Void, Never>)? {
        pane?.watcherInstallation ?? controller?.watcherInstallation
    }

    func navigate(_ url: URL) throws -> Task<Void, Never> {
        if let pane { pane.navigate(url) } else { controller!.navigate(url) }
        return try capture()
    }

    func navigateFromAddress(_ url: URL) throws -> Task<Void, Never> {
        let navigate = try #require(address.navigate)
        navigate(url)
        return try capture()
    }

    func capture() throws -> Task<Void, Never> {
        let task = try #require(pane?.task ?? controller?.listingTask)
        tasks.append(task)
        return task
    }

    func refresh() throws -> Task<Void, Never> {
        if let pane { pane.refresh() } else { controller!.refresh(nil) }
        return try capture()
    }

    func cell() throws -> DetailsTagCell {
        controller?.window?.contentView?.layoutSubtreeIfNeeded()
        let table = browser.table
        let column = try #require(table.tableColumns.firstIndex { $0.identifier.rawValue == "tags" })
        table.scrollRowToVisible(0)
        table.layoutSubtreeIfNeeded()
        let cell = try #require(table.view(atColumn: column, row: 0, makeIfNecessary: true) as? DetailsTagCell)
        cell.layoutSubtreeIfNeeded()
        #expect(cell.window === controller?.window)
        #expect(table.row(for: cell) == 0)
        return cell
    }

    func buttons(_ cell: DetailsTagCell) throws -> (activate: NSButton, remove: NSButton) {
        let activate = try #require(cell.subviews.first as? NSButton)
        activate.layoutSubtreeIfNeeded()
        let remove = try #require(activate.subviews.compactMap { $0 as? NSButton }.first)
        return (activate, remove)
    }

    func deliver(_ button: NSButton) throws {
        let action = try #require(button.action)
        #expect(button.sendAction(action, to: button.target))
    }

    func terminate(_ task: Task<Void, Never>, _ request: ControlledWidthListing.Request, outcome: Int) async {
        if outcome < 3 { task.cancel() }
        switch outcome {
        case 1, 5: request.finish()
        case 2, 4: request.finish(POSIXError(.EIO))
        default: request.finish(CancellationError())
        }
        await task.value
    }

    func completeActionRefresh() async throws {
        try #require(browser.detailsTagActionEpoch == nil)
        let request = await reader.next()
        let task = try capture()
        await request.deliver(browser.entries, finished: true)
        request.finish()
        await task.value
        await controller?.drainTagPreparation()
    }

    func metadataActivationAvailable() -> Bool {
        let capture = browser.captureDetailsTagActivation
        var admitted = false
        browser.captureDetailsTagActivation = { folder, token in
            let activation = capture?(folder, token)
            admitted = activation != nil
            return activation
        }
        defer { browser.captureDetailsTagActivation = capture }
        _ = browser.tableView(browser.table, viewFor: NSTableColumn(identifier: NSUserInterfaceItemIdentifier("tags")), row: 0)
        return admitted
    }

    func stop() {
        if let pane { pane.stop() }
        else if let controller, let window = controller.window {
            controller.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
        }
    }

    func entry(_ folder: URL, _ name: String) -> FileEntry {
        let url = folder.appendingPathComponent(name)
        return FileEntry(url: url, id: url.path, name: name, isDirectory: false, isPackage: false,
                         isSymbolicLink: false, isPlaceholder: false, size: 12,
                         modified: Date(timeIntervalSince1970: 100), created: Date(timeIntervalSince1970: 50),
                         kind: "Text", typeIdentifier: "public.plain-text", tags: [FileTag("Retained", color: 4)])
    }

    func accept(_ folder: URL) async throws {
        let task = try navigate(folder)
        let request = await reader.next()
        await request.deliver([entry(folder, "retained.txt")], finished: true)
        request.finish()
        await task.value
        await (pane?.gitTask ?? controller?.gitTask)?.value
        try tags.seed(folder.appendingPathComponent("retained.txt"))
        browser.editDetailsColumn(.tags, visible: true)
        browser.acceptDetailsWidths(["tags": 600])
        browser.select(urls: [folder.appendingPathComponent("retained.txt")])
        browser.iconSize = 80
        browser.groupDirection = .ascending
        if let pane {
            pane.options.showHidden = true
            pane.options.foldersFirst = false
        } else {
            controller!.options.showHidden = true
            controller!.options.foldersFirst = false
        }
    }

    func cleanup() async {
        // Both delegates are retained across cancellation and task draining.
        NSApp.delegate = application
        tasks += [pane?.task, controller?.listingTask, pane?.gitTask, controller?.gitTask].compactMap { $0 }
        tasks += Array(address.folderTasks.values)
        let panes = [pane, controller?.companion].compactMap { $0 }
        for pane in panes {
            tasks += [pane.task, pane.gitTask, pane.browser.detailsFitTask, pane.browser.automaticDetailsFitTask].compactMap { $0 }
            tasks += Array(pane.address.folderTasks.values)
        }
        let searches = [controller?.scopedTagSearch].compactMap { $0 } + panes.map(\.scopedTagSearch)
        let queries = searches.compactMap(\.queryTask)
        tasks += searches.compactMap(\.deliveryTask)
        tasks += [browser.detailsFitTask, browser.automaticDetailsFitTask].compactMap { $0 }
        controller?.cancelTagPreparation()
        application.operationTask?.cancel()
        stop()
        for pane in panes { pane.closePane() }
        address.cancelPendingWork()
        controller?.headerTabs.stopTracking()
        for task in tasks { task.cancel() }
        reader.cancelAll()
        await tags.preparation.release()
        await tags.mutation.release()
        for task in tasks { await task.value }
        await application.operationTask?.value
        await controller?.drainTagPreparation()
        await controller?.browser.gitCommitDetails.shutdown()
        for pane in panes {
            await pane.drainGitStatus()
            await pane.browser.gitCommitDetails.shutdown()
        }
        if controller?.companion != nil { controller?.toggleDualPane(nil) }
        for query in queries { _ = await query.result }
        #expect(tags.state.withLock { $0.descriptors.isEmpty })
        if let controller {
            for sheet in controller.window?.sheets ?? [] { controller.window?.endSheet(sheet) }
            controller.window?.delegate = nil
            controller.close()
        }
        application.controllers = []
        controller = nil
        pane = nil
        tasks.removeAll()
        NSApp.delegate = previousDelegate
        for (key, value) in preferences { UserDefaults.standard.set(value, forKey: key) }
        defaults.removePersistentDomain(forName: suite)
        do { try FileManager.default.removeItem(at: container) }
        catch { Issue.record(error) }
        withExtendedLifetime(application) {}
    }
}

@MainActor
private struct CancellationRetainedState: Equatable {
    let history: NavigationHistory
    let address: URL?
    let options: BrowseOptions
    let entries: [FileEntry]
    let selection: [URL]
    let mode: FileBrowser.ViewMode
    let grouping: FileGrouping
    let direction: FileGroupDirection
    let dateUnit: FileGroupDateUnit
    let size: CGFloat
    let columnFolder: URL?
    let columns: [String]
    let widths: [CGFloat]

    init(_ fixture: ListingCancellationFixture) {
        history = fixture.history
        address = fixture.address.current
        options = fixture.options
        let browser = fixture.browser
        entries = browser.entries
        selection = browser.selected.map(\.url)
        mode = browser.viewMode
        grouping = browser.iconGrouping
        direction = browser.groupDirection
        dateUnit = browser.groupDateUnit
        size = browser.iconSize
        columnFolder = browser.acceptedColumnFolder
        columns = browser.table.tableColumns.map(\.identifier.rawValue)
        widths = browser.table.tableColumns.map(\.width)
    }
}

@MainActor
private func withListingCancellationFixture(primary: Bool, restoring: Bool = false,
    _ body: @MainActor (ListingCancellationFixture) async throws -> Void) async throws {
    var fixture: ListingCancellationFixture? = try autoreleasepool { try ListingCancellationFixture(primary: primary, restoring: restoring) }
    weak var weakFixture = fixture
    do { try await body(fixture!) }
    catch {
        await fixture!.cleanup()
        fixture = nil
        #expect(weakFixture == nil)
        throw error
    }
    await fixture!.cleanup()
    fixture = nil
    #expect(weakFixture == nil)
}

extension AppKitWindowTests {
    @Suite(.timeLimit(.minutes(1))) @MainActor
    struct ListingCancellationRecoveryTests {
        @Test(arguments: [true, false], Array(0..<9))
        func addressNavigationSettlesAtVolumeRelease(primary: Bool, scenario: Int) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let owner = try #require(fixture.controller)
                let controls = try fixture.buttons(fixture.cell())
                let origin = try #require(owner.captureTagEditOrigin())
                let watcher = try #require(fixture.watcher)
                let retained = CancellationRetainedState(fixture)
                var selections = 0
                let selectionChanged = fixture.browser.selectionChanged
                fixture.browser.selectionChanged = { entries in selections += 1; selectionChanged?(entries) }
                let destination = fixture.root.appendingPathComponent("pending", isDirectory: true)
                let task = try fixture.navigateFromAddress(destination)
                let request = await fixture.reader.next()
                #expect(fixture.browser.status.stringValue.hasPrefix("Loading"))
                owner.releaseVolume(destination)
                #expect(fixture.browser.status.stringValue == "Navigation stopped for volume operation.")
                if primary { #expect(!owner.loading) }
                else {
                    #expect(fixture.pane?.hasPendingListingRequest == false)
                    #expect(fixture.pane?.canEditDetailsColumns == false)
                    #expect(fixture.pane?.gitTask == nil)
                }
                #expect(CancellationRetainedState(fixture) == retained)
                if primary { #expect(owner.saved.path == fixture.root.path) }
                #expect(fixture.browser.detailsTagActionEpoch == nil)
                let restoredWatcher = try #require(fixture.watcher)
                #expect(restoredWatcher.location == fixture.root)
                #expect(restoredWatcher.generation != watcher.generation)
                await watcher.callback().value
                #expect(fixture.reads == 2)
                switch scenario / 3 {
                case 1: owner.volumeRemoved(destination)
                case 2: owner.resumeVolume(destination)
                default: break
                }
                #expect(fixture.browser.status.stringValue == "Navigation stopped for volume operation.")
                #expect(CancellationRetainedState(fixture) == retained)
                await request.deliver([fixture.entry(destination, "late.txt")], finished: true)
                await fixture.terminate(task, request, outcome: [0, 4, 5][scenario % 3])
                try fixture.deliver(controls.activate)
                try fixture.deliver(controls.remove)
                owner.editTags(nil)
                #expect(owner.captureTagEditOrigin() == nil)
                #expect(!origin.isCurrent())
                #expect(fixture.browser.detailsTagActionEpoch == nil)
                #expect(CancellationRetainedState(fixture) == retained)
                #expect(fixture.browser.status.stringValue == "Navigation stopped for volume operation.")
                #expect(fixture.reads == 2 && fixture.errors == 0 && selections == 0)
                #expect(fixture.tags.state.withLock { $0.preparations == 0 && $0.writes.isEmpty })
            }
        }

        @Test(arguments: [true, false], Array(0..<4))
        func unrelatedVolumeOutcomePreservesNewAddressRequest(primary: Bool, scenario: Int) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let owner = try #require(fixture.controller)
                let origin = try #require(owner.captureTagEditOrigin())
                let volume = fixture.root.appendingPathComponent("pending", isDirectory: true)
                let oldTask = try fixture.navigateFromAddress(volume)
                let oldRequest = await fixture.reader.next()
                owner.releaseVolume(volume)
                let destination = fixture.root.appendingPathComponent("replacement", isDirectory: true)
                let task = try fixture.navigateFromAddress(destination)
                let request = await fixture.reader.next()
                if scenario >= 2 {
                    await request.deliver([fixture.entry(destination, "new.txt")], finished: true)
                    request.finish()
                    await task.value
                }
                let retained = CancellationRetainedState(fixture)
                let status = fixture.browser.status.stringValue
                let epoch = fixture.browser.detailsTagActionEpoch
                if scenario % 2 == 0 { owner.volumeRemoved(volume) }
                else { owner.resumeVolume(volume) }
                await oldRequest.deliver([fixture.entry(volume, "late.txt")], finished: true)
                await fixture.terminate(oldTask, oldRequest, outcome: 5)
                #expect(CancellationRetainedState(fixture) == retained)
                #expect(fixture.browser.status.stringValue == status)
                #expect(fixture.browser.detailsTagActionEpoch == epoch)
                #expect(!origin.isCurrent())
                #expect(fixture.reads == 3 && fixture.errors == 0)
                if scenario < 2 {
                    await request.deliver([fixture.entry(destination, "new.txt")], finished: true)
                    request.finish()
                    await task.value
                }
                #expect(fixture.history.location == .folder(destination))
                #expect(fixture.browser.detailsTagActionEpoch != nil)
            }
        }

        @Test(arguments: [true, false], [true, false])
        func acceptedVolumeKeepsExistingOutcomePolicy(primary: Bool, removed: Bool) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let owner = try #require(fixture.controller)
                owner.releaseVolume(fixture.root)
                #expect(fixture.browser.detailsTagActionEpoch == nil)
                if removed { owner.volumeRemoved(fixture.root) }
                else { owner.resumeVolume(fixture.root) }
                if removed && primary {
                    #expect(fixture.history.location == .home)
                    #expect(!owner.loading)
                    #expect(fixture.reads == 1)
                } else {
                    let request = await fixture.reader.next()
                    let task = try fixture.capture()
                    let expected = removed ? FileManager.default.homeDirectoryForCurrentUser : fixture.root
                    #expect(request.url == expected)
                    if removed {
                        // Observe the Home-folder request without accepting data or opening a watcher there.
                        await fixture.terminate(task, request, outcome: 0)
                    } else {
                        await request.deliver([fixture.entry(expected, "accepted.txt")], finished: true)
                        request.finish()
                        await task.value
                        #expect(fixture.history.location == .folder(expected))
                        #expect(fixture.browser.detailsTagActionEpoch != nil)
                    }
                    #expect(fixture.reads == 2)
                }
            }
        }

        @Test(arguments: [true, false], [true, false])
        func sameVolumeNewAcceptanceStillUsesURLBasedOutcomePolicy(primary: Bool, removed: Bool) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let owner = try #require(fixture.controller)
                let volume = fixture.root.appendingPathComponent("pending", isDirectory: true)
                let oldTask = try fixture.navigateFromAddress(volume)
                let oldRequest = await fixture.reader.next()
                owner.releaseVolume(volume)
                let destination = volume.appendingPathComponent("newer", isDirectory: true)
                let task = try fixture.navigateFromAddress(destination)
                let request = await fixture.reader.next()
                await request.deliver([fixture.entry(destination, "new.txt")], finished: true)
                request.finish()
                await task.value
                // URL-only outcomes intentionally still affect a newer accepted route on the same volume.
                if removed { owner.volumeRemoved(volume) }
                else { owner.resumeVolume(volume) }
                if removed && primary {
                    #expect(fixture.history.location == .home)
                    #expect(fixture.reads == 3)
                } else {
                    let outcomeRequest = await fixture.reader.next()
                    let outcomeTask = try fixture.capture()
                    let expected = removed ? FileManager.default.homeDirectoryForCurrentUser : destination
                    #expect(outcomeRequest.url == expected)
                    if removed { await fixture.terminate(outcomeTask, outcomeRequest, outcome: 0) }
                    else {
                        await outcomeRequest.deliver([fixture.entry(expected, "outcome.txt")], finished: true)
                        outcomeRequest.finish()
                        await outcomeTask.value
                        #expect(fixture.history.location == .folder(expected))
                    }
                    #expect(fixture.reads == 4)
                }
                let retained = CancellationRetainedState(fixture)
                let status = fixture.browser.status.stringValue
                await oldRequest.deliver([fixture.entry(volume, "late.txt")], finished: true)
                await fixture.terminate(oldTask, oldRequest, outcome: 4)
                #expect(CancellationRetainedState(fixture) == retained)
                #expect(fixture.browser.status.stringValue == status)
            }
        }

        @Test
        func releasedStartupRestoreDropsOnlyUnacceptedSavedPath() async throws {
            try await withListingCancellationFixture(primary: true, restoring: true) { fixture in
                let owner = try #require(fixture.controller)
                let task = try fixture.capture()
                let request = await fixture.reader.next()
                let destination = request.url
                #expect(owner.saved.path == destination.path)
                let retained = CancellationRetainedState(fixture)
                owner.releaseVolume(destination)
                #expect(!owner.loading)
                #expect(owner.saved.path == nil)
                #expect(fixture.browser.status.stringValue == "Navigation stopped for volume operation.")
                owner.volumeRemoved(destination)
                owner.resumeVolume(destination)
                await request.deliver([fixture.entry(destination, "late.txt")], finished: true)
                await fixture.terminate(task, request, outcome: 5)
                #expect(CancellationRetainedState(fixture) == retained)
                #expect(fixture.browser.status.stringValue == "Navigation stopped for volume operation.")
                #expect(fixture.reads == 1 && fixture.errors == 0)
            }
        }

        @Test(arguments: [true, false])
        func retainedWatcherEventRecoversOnlyThroughNewAcceptance(primary: Bool) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let owner = try #require(fixture.controller)
                let volume = fixture.root.appendingPathComponent("pending", isDirectory: true)
                let task = try fixture.navigateFromAddress(volume)
                let request = await fixture.reader.next()
                owner.releaseVolume(volume)
                await fixture.terminate(task, request, outcome: 5)
                #expect(fixture.browser.detailsTagActionEpoch == nil)
                #expect(fixture.reads == 2)
                let watcher = try #require(fixture.watcher)
                await watcher.callback().value
                let refresh = await fixture.reader.next()
                let refreshTask = try fixture.capture()
                #expect(refresh.url == fixture.root)
                #expect(fixture.browser.detailsTagActionEpoch == nil)
                await refresh.deliver(fixture.browser.entries, finished: true)
                refresh.finish()
                await refreshTask.value
                #expect(fixture.browser.detailsTagActionEpoch != nil)
                #expect(fixture.reads == 3)
                if !primary { #expect(fixture.pane?.canEditDetailsColumns == true) }
            }
        }

        @Test(arguments: [true, false], [true, false])
        func volumeReleaseDoesNotReviveEditorOrPreparation(primary: Bool, sheet: Bool) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let owner = try #require(fixture.controller)
                var completion: (@MainActor (NSApplication.ModalResponse) -> Void)?
                owner.fileCommandSheet = { alert, _, callback in
                    if alert.accessoryView is NSTokenField { completion = callback }
                    else { callback(.alertFirstButtonReturn) }
                }
                if !sheet { fixture.tags.state.withLock { $0.pausePreparation = true } }
                owner.editTags(nil)
                if sheet { await owner.drainTagPreparation(); try #require(completion != nil) }
                else { await fixture.tags.preparation.wait() }
                let destination = fixture.root.appendingPathComponent("pending", isDirectory: true)
                let task = try fixture.navigateFromAddress(destination)
                let request = await fixture.reader.next()
                owner.releaseVolume(destination)
                await fixture.terminate(task, request, outcome: 4)
                if sheet { completion?(.alertFirstButtonReturn) }
                else { await fixture.tags.preparation.release(); await owner.drainTagPreparation() }
                #expect(fixture.browser.status.stringValue == "Navigation stopped for volume operation.")
                #expect(fixture.browser.detailsTagActionEpoch == nil)
                #expect(fixture.tags.state.withLock { $0.writes.isEmpty })
                #expect(fixture.application.operationTask == nil)
                #expect(fixture.reads == 2)
            }
        }

        @Test(arguments: [true, false], Array(0..<8))
        func volumeOutcomeKeepsHomeScopedAndRetiredOwnersDistinct(primary: Bool, scenario: Int) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let owner = try #require(fixture.controller)
                let destination = fixture.root.appendingPathComponent("pending", isDirectory: true)
                let task = try fixture.navigateFromAddress(destination)
                let request = await fixture.reader.next()
                owner.releaseVolume(destination)
                switch scenario / 2 {
                case 0:
                    if let pane = fixture.pane { pane.navigate(.home) } else { owner.showHome() }
                case 1:
                    let scope = try ScopedTagLocation(tag: "Retained", roots: [fixture.root])
                    if let pane = fixture.pane { pane.navigate(.scopedTag(scope)) }
                    else { owner.navigate(.scopedTag(scope)) }
                case 2: owner.windowWillClose(Notification(name: NSWindow.willCloseNotification))
                default:
                    if primary { owner.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
                    else {
                        owner.openCompanion(.home)
                        owner.companion?.address.readFolders = { _, _ in [] }
                    }
                }
                let retained = CancellationRetainedState(fixture)
                if scenario % 2 == 0 { owner.volumeRemoved(destination) }
                else { owner.resumeVolume(destination) }
                let status = fixture.browser.status.stringValue
                await request.deliver([fixture.entry(destination, "late.txt")], finished: true)
                await fixture.terminate(task, request, outcome: 5)
                #expect(CancellationRetainedState(fixture) == retained)
                #expect(fixture.browser.status.stringValue == status)
                #expect(fixture.browser.detailsTagActionEpoch == nil)
                #expect(fixture.reads == 2 && fixture.errors == 0)
                if scenario / 2 == 3, !primary {
                    #expect(owner.companion !== fixture.pane)
                    #expect(owner.companion?.route == .home)
                }
            }
        }

        @Test(arguments: [true, false], Array(0..<20))
        func recoveredNativeActionsUseNewEpochWithoutReplacingRows(primary: Bool, scenario: Int) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let owner = try #require(fixture.controller)
                let oldCell = try fixture.cell()
                let old = try fixture.buttons(oldCell)
                let oldOrigin = try #require(owner.captureTagEditOrigin())
                let oldEpoch = try #require(fixture.browser.detailsTagActionEpoch)
                let retained = CancellationRetainedState(fixture)
                var selections = 0
                let selectionChanged = fixture.browser.selectionChanged
                fixture.browser.selectionChanged = { entries in selections += 1; selectionChanged?(entries) }
                let task = try fixture.navigate(fixture.root.appendingPathComponent("pending"))
                let request = await fixture.reader.next()
                #expect(fixture.browser.detailsTagActionEpoch == nil)
                #expect(owner.captureTagEditOrigin() == nil)
                try fixture.deliver(old.activate)
                try fixture.deliver(old.remove)
                let pendingAdd = NSMenuItem()
                pendingAdd.representedObject = FileTag("Pending")
                owner.toggleTag(pendingAdd)
                owner.editTags(nil)
                #expect(fixture.tags.state.withLock { $0.preparations } == 0)
                await fixture.terminate(task, request, outcome: scenario / 4)
                #expect(CancellationRetainedState(fixture) == retained)
                #expect(fixture.reads == 2 && selections == 0)
                #expect(fixture.browser.detailsTagActionEpoch != nil)
                #expect(fixture.browser.detailsTagActionEpoch != oldEpoch)
                #expect(!oldOrigin.isCurrent())
                let freshOrigin = try #require(owner.captureTagEditOrigin())
                #expect(freshOrigin.isCurrent())
                let freshCell = try fixture.cell()
                #expect(freshCell === oldCell)
                let fresh = try fixture.buttons(freshCell)
                #expect(fresh.activate !== old.activate && fresh.remove !== old.remove)
                try fixture.deliver(old.activate)
                try fixture.deliver(old.remove)
                #expect(fixture.history.location == .folder(fixture.root))
                #expect(fixture.tags.state.withLock { $0.preparations } == 0)
                #expect(fixture.reads == 2)
                switch scenario % 4 {
                case 0:
                    try fixture.deliver(fresh.activate)
                    let scope = try ScopedTagLocation(tag: "Retained", roots: [fixture.root])
                    #expect(fixture.history.location == .scopedTag(scope))
                    #expect(fixture.reads == 2)
                case 1:
                    let menu = NSMenuItem()
                    menu.representedObject = FileTag("Added", color: 6)
                    owner.toggleTag(menu)
                    await owner.drainTagPreparation()
                    await fixture.application.operationTask?.value
                    try #require(fixture.tags.state.withLock { $0.writes } == retained.selection)
                    #expect(try fixture.tags.strings(retained.selection[0]).contains("Added\n6"))
                    try await fixture.completeActionRefresh()
                case 2:
                    var editorPresented = false
                    owner.fileCommandSheet = { alert, _, completion in
                        if let field = alert.accessoryView as? NSTokenField {
                            editorPresented = true
                            field.objectValue = ["Retained", "Keep", "Edited"]
                        }
                        completion(.alertFirstButtonReturn)
                    }
                    owner.editTags(nil)
                    await owner.drainTagPreparation()
                    await fixture.application.operationTask?.value
                    #expect(editorPresented)
                    try #require(fixture.tags.state.withLock { $0.writes } == retained.selection)
                    #expect(try fixture.tags.strings(retained.selection[0]).contains("Edited\n0"))
                    try await fixture.completeActionRefresh()
                default:
                    try fixture.deliver(fresh.remove)
                    let preparation = try #require(owner.tagPreparationTasks.values.first)
                    await preparation.value
                    await fixture.application.operationTask?.value
                    try #require(fixture.tags.state.withLock { $0.writes } == retained.selection)
                    #expect(try fixture.tags.strings(retained.selection[0]) == ["Keep\n2"])
                    try await fixture.completeActionRefresh()
                    #expect(fixture.browser.status.stringValue == "Tag removed.")
                }
            }
        }

        @Test(arguments: [true, false], ["home", "scoped", "closed", "replaced", "acceptedVolume", "pendingVolume"])
        func invalidatedOwnerCannotRecoverFromLateTerminal(primary: Bool, invalidation: String) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let owner = try #require(fixture.controller)
                let controls = try fixture.buttons(fixture.cell())
                let origin = try #require(owner.captureTagEditOrigin())
                let destination = fixture.root.appendingPathComponent("pending", isDirectory: true)
                let task = try fixture.navigateFromAddress(destination)
                let request = await fixture.reader.next()
                switch invalidation {
                case "home":
                    if let pane = fixture.pane { pane.navigate(.home) } else { owner.showHome() }
                case "scoped":
                    let scope = try ScopedTagLocation(tag: "Retained", roots: [fixture.root])
                    if let pane = fixture.pane { pane.navigate(.scopedTag(scope)) } else { owner.navigate(.scopedTag(scope)) }
                case "closed": owner.windowWillClose(Notification(name: NSWindow.willCloseNotification))
                case "replaced":
                    if primary { owner.windowWillClose(Notification(name: NSWindow.willCloseNotification)) }
                    else {
                        owner.openCompanion(.home)
                        owner.companion?.address.readFolders = { _, _ in [] }
                    }
                case "acceptedVolume": owner.releaseVolume(fixture.root)
                case "pendingVolume":
                    owner.releaseVolume(destination)
                    #expect(fixture.browser.status.stringValue == "Navigation stopped for volume operation.")
                    if primary { #expect(!owner.loading) }
                default: Issue.record("Unknown owner invalidation")
                }
                let retained = CancellationRetainedState(fixture)
                let status = fixture.browser.status.stringValue
                await request.deliver([fixture.entry(destination, "late.txt")], finished: true)
                await fixture.terminate(task, request, outcome: 4)
                try fixture.deliver(controls.activate)
                try fixture.deliver(controls.remove)
                #expect(fixture.browser.detailsTagActionEpoch == nil)
                #expect(!origin.isCurrent())
                #expect(CancellationRetainedState(fixture) == retained)
                #expect(fixture.browser.status.stringValue == status)
                #expect(fixture.tags.state.withLock { $0.preparations == 0 && $0.writes.isEmpty })
                #expect(fixture.reads == 2)
            }
        }

        @Test(arguments: [true, false])
        func admittedMutationRetainsReceiptWhileRecoverySuppressesOldOutcome(primary: Bool) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let owner = try #require(fixture.controller)
                let url = try #require(fixture.browser.selected.first?.url)
                let origin = try #require(owner.captureTagEditOrigin())
                var admitted = false
                owner.prepareTags(origin: origin) { result in
                    guard case .success(let session) = result else { Issue.record("Preparation failed"); return }
                    fixture.tags.state.withLock { $0.pauseMutation = true }
                    admitted = fixture.application.applyTagEdit(session, changes: session.toggling(FileTag("Added"))) { message in
                        owner.deliverTagOutcome(message, origin: origin)
                    }
                }
                await owner.drainTagPreparation()
                await fixture.tags.mutation.wait()
                #expect(admitted)
                let task = try fixture.navigate(fixture.root.appendingPathComponent("pending"))
                let request = await fixture.reader.next()
                await fixture.terminate(task, request, outcome: 0)
                let status = fixture.browser.status.stringValue
                await fixture.tags.mutation.release()
                await fixture.application.operationTask?.value
                #expect(fixture.tags.state.withLock { $0.writes } == [url])
                #expect(fixture.application.undoStack.last?.first?.tagReceipt?.verified == true)
                #expect(fixture.application.undoStack.last?.first?.tagReceipt?.snapshot.logicalURL == url)
                #expect(fixture.browser.status.stringValue == status && fixture.reads == 2)
            }
        }

        @Test(arguments: [true, false], ["rows", "selection", "snapshotless"])
        func recoveryRequiresUnchangedAcceptedState(primary: Bool, invalidation: String) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let task = try fixture.navigate(fixture.root.appendingPathComponent("pending"))
                let request = await fixture.reader.next()
                if invalidation == "rows" { fixture.browser.entries = fixture.browser.entries }
                if invalidation == "selection" { fixture.browser.select(urls: []) }
                await fixture.terminate(task, request, outcome: invalidation == "snapshotless" ? 5 : 0)
                #expect(fixture.browser.detailsTagActionEpoch == nil)
                #expect(fixture.controller?.captureTagEditOrigin() == nil)
                #expect(!fixture.metadataActivationAvailable())
                #expect(fixture.reads == 2)
            }
        }

        @Test(arguments: [true, false], ["binding", "row", "tag", "selection", "owner"])
        func pausedRemovalCannotReviveAfterRecovery(primary: Bool, invalidation: String) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let owner = try #require(fixture.controller)
                let cell = try fixture.cell()
                fixture.tags.state.withLock { $0.pausePreparation = true }
                try fixture.deliver(fixture.buttons(cell).remove)
                try #require(!owner.tagPreparationTasks.isEmpty)
                await fixture.tags.preparation.wait()
                switch invalidation {
                case "binding": cell.configure(tags: [FileTag("Retained", color: 4)], font: .systemFont(ofSize: 13), rowHeight: 30)
                case "row": cell.removeFromSuperview()
                case "tag": cell.configure(tags: [FileTag("Changed")], font: .systemFont(ofSize: 13), rowHeight: 30)
                case "selection": fixture.browser.select(urls: [])
                case "owner":
                    if let pane = fixture.pane { pane.stop() } else { fixture.browser.suspendFolderSurface() }
                default: Issue.record("Unknown invalidation")
                }
                let task = try fixture.navigate(fixture.root.appendingPathComponent("pending"))
                let request = await fixture.reader.next()
                await fixture.terminate(task, request, outcome: 4)
                let status = fixture.browser.status.stringValue
                await fixture.tags.preparation.release()
                await owner.drainTagPreparation()
                #expect(fixture.tags.state.withLock { $0.writes.isEmpty })
                #expect(fixture.application.operationTask == nil)
                #expect(fixture.browser.status.stringValue == status)
                #expect(fixture.reads == 2)
            }
        }

        @Test(arguments: [true, false], Array(0..<10))
        func editorAndPreparationOriginsStayStaleAfterRecovery(primary: Bool, scenario: Int) async throws {
            let sheet = scenario < 5
            let invalidation = ["binding", "row", "tag", "selection", "owner"][scenario % 5]
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let owner = try #require(fixture.controller)
                let cell = try fixture.cell()
                var completion: (@MainActor (NSApplication.ModalResponse) -> Void)?
                var sheets = 0
                owner.fileCommandSheet = { alert, _, callback in
                    if alert.accessoryView is NSTokenField {
                        sheets += 1
                        completion = callback
                    } else { callback(.alertFirstButtonReturn) }
                }
                if !sheet { fixture.tags.state.withLock { $0.pausePreparation = true } }
                owner.editTags(nil)
                try #require(!owner.tagPreparationTasks.isEmpty)
                if sheet { await owner.drainTagPreparation(); #expect(sheets == 1) }
                else { await fixture.tags.preparation.wait() }
                switch invalidation {
                case "binding": cell.configure(tags: [FileTag("Retained", color: 4)], font: .systemFont(ofSize: 13), rowHeight: 30)
                case "row": cell.removeFromSuperview()
                case "tag": cell.configure(tags: [FileTag("Changed")], font: .systemFont(ofSize: 13), rowHeight: 30)
                case "selection": fixture.browser.select(urls: [])
                case "owner":
                    if let pane = fixture.pane { pane.stop() } else { fixture.browser.suspendFolderSurface() }
                default: Issue.record("Unknown invalidation")
                }
                let task = try fixture.navigate(fixture.root.appendingPathComponent("pending"))
                let request = await fixture.reader.next()
                await fixture.terminate(task, request, outcome: 4)
                let status = fixture.browser.status.stringValue
                if sheet { completion?(.alertFirstButtonReturn) }
                else { await fixture.tags.preparation.release(); await owner.drainTagPreparation() }
                #expect(sheets == (sheet ? 1 : 0))
                #expect(fixture.tags.state.withLock { $0.writes.isEmpty })
                #expect(fixture.application.operationTask == nil)
                #expect(fixture.browser.status.stringValue == status && fixture.reads == 2)
            }
        }

        @Test(arguments: [true, false])
        func removalStatusRequiresAcceptanceOfItsRequestedRefresh(primary: Bool) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let owner = try #require(fixture.controller)
                try fixture.deliver(fixture.buttons(fixture.cell()).remove)
                let preparation = try #require(owner.tagPreparationTasks.values.first)
                await preparation.value
                await fixture.application.operationTask?.value
                let request = await fixture.reader.next()
                let task = try fixture.capture()
                await fixture.terminate(task, request, outcome: 0)
                await owner.drainTagPreparation()
                #expect(fixture.browser.detailsTagActionEpoch != nil)
                #expect(fixture.browser.status.stringValue != "Tag removed.")
                #expect(fixture.reads == 2)
            }
        }

        @Test(arguments: [true, false], [0, 1, 2, 3])
        func cancellationBeforeAcceptanceRetainsStateAndRecoversWatcher(primary: Bool, outcome: Int) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let retained = CancellationRetainedState(fixture)
                #expect(fixture.metadataActivationAvailable())
                let oldWatcher = try #require(fixture.watcher)
                let task = try fixture.navigate(fixture.root.appendingPathComponent("destination"))
                let request = await fixture.reader.next()
                if outcome != 3 { task.cancel() }
                // The delivery runs inside the cancelled reader, not the test task.
                if outcome != 3 {
                    await request.deliver([fixture.entry(request.url, "late.txt")], finished: true)
                }
                switch outcome {
                case 1: request.finish()
                case 2: request.finish(POSIXError(.EIO))
                default: request.finish(CancellationError())
                }
                await task.value
                #expect(CancellationRetainedState(fixture) == retained)
                #expect(!fixture.browser.status.stringValue.lowercased().contains("loading"))
                #expect(fixture.browser.status.stringValue.contains("cancelled"))
                #expect(fixture.reads == 2)
                #expect(fixture.metadataActivationAvailable())
                #expect(fixture.errors == 0)
                #expect(fixture.controller?.window?.attachedSheet == nil)
                let recovered = try #require(fixture.watcher)
                #expect(recovered.location == fixture.root)
                #expect(recovered.generation != oldWatcher.generation)
                await oldWatcher.callback().value
                #expect(fixture.reads == 2)
                await recovered.callback().value
                let refreshed = try fixture.capture()
                let refreshRequest = await fixture.reader.next()
                #expect(refreshRequest.url == fixture.root)
                await refreshRequest.deliver(retained.entries, finished: true)
                refreshRequest.finish()
                await refreshed.value
                #expect(fixture.reads == 3)
                let explicit = try fixture.refresh()
                let explicitRequest = await fixture.reader.next()
                await explicitRequest.deliver(retained.entries, finished: true)
                explicitRequest.finish()
                await explicit.value
                #expect(fixture.reads == 4)
                #expect(fixture.metadataActivationAvailable())
                #expect(!fixture.browser.status.stringValue.lowercased().contains("loading"))
            }
        }

        @Test(arguments: [true, false], [0, 1, 2])
        func partialCancellationHandlesThrowNormalReturnAndLateError(primary: Bool, outcome: Int) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let destination = fixture.root.appendingPathComponent("accepted", isDirectory: true)
                try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
                let task = try fixture.navigate(destination)
                let request = await fixture.reader.next()
                await request.deliver([fixture.entry(destination, "partial.txt")])
                let acceptedEpoch = try #require(fixture.browser.detailsTagActionEpoch)
                let accepted = CancellationRetainedState(fixture)
                task.cancel()
                await request.deliver([fixture.entry(destination, "late.txt")], finished: true)
                switch outcome {
                case 0: request.finish(CancellationError())
                case 1: request.finish()
                default: request.finish(POSIXError(.EIO))
                }
                await task.value
                #expect(fixture.browser.detailsTagActionEpoch == acceptedEpoch)
                #expect(CancellationRetainedState(fixture) == accepted)
                #expect(fixture.history.current == destination)
                #expect(fixture.browser.status.stringValue.contains("partial results"))
                #expect(fixture.browser.status.stringValue.contains("1"))
                #expect(!fixture.browser.status.stringValue.lowercased().contains("loading"))
                #expect(fixture.reads == 2)
                #expect(fixture.errors == 0)
                #expect(fixture.controller?.window?.attachedSheet == nil)
                #expect(fixture.watcher?.location == destination)
                fixture.browser.select(urls: [destination.appendingPathComponent("partial.txt")])
                #expect(fixture.browser.status.stringValue.contains("partial results"))
                fixture.browser.select(urls: [])
                #expect(fixture.browser.status.stringValue.contains("partial results"))
                #expect(fixture.reads == 2)
                let refresh = try fixture.refresh()
                let replacement = await fixture.reader.next()
                await replacement.deliver(accepted.entries, finished: true)
                replacement.finish()
                await refresh.value
                #expect(!fixture.browser.status.stringValue.contains("partial results"))
                #expect(!fixture.browser.status.stringValue.lowercased().contains("loading"))
                #expect(fixture.reads == 3)
            }
        }

        @Test(arguments: [true, false], [0, 1, 2])
        func supersededCancellationCannotFinishReplacement(primary: Bool, outcome: Int) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let controls = try fixture.buttons(fixture.cell())
                let origin = try #require(fixture.controller?.captureTagEditOrigin())
                let oldTask = try fixture.navigate(fixture.root.appendingPathComponent("old"))
                let old = await fixture.reader.next()
                let replacementTask = try fixture.navigate(fixture.root.appendingPathComponent("replacement"))
                let replacement = await fixture.reader.next()
                let pending = CancellationRetainedState(fixture)
                let status = fixture.browser.status.stringValue
                await old.deliver([fixture.entry(old.url, "late.txt")], finished: true)
                switch outcome {
                case 0: old.finish(CancellationError())
                case 1: old.finish()
                default: old.finish(POSIXError(.EIO))
                }
                await oldTask.value
                try fixture.deliver(controls.activate)
                try fixture.deliver(controls.remove)
                #expect(!origin.isCurrent())
                #expect(fixture.browser.detailsTagActionEpoch == nil)
                #expect(fixture.tags.state.withLock { $0.preparations == 0 })
                #expect(CancellationRetainedState(fixture) == pending)
                #expect(fixture.browser.status.stringValue == status)
                #expect(status.lowercased().contains("loading"))
                #expect(fixture.reads == 3)
                #expect(fixture.watcher == nil)
                #expect(fixture.errors == 0)
                #expect(fixture.controller?.window?.attachedSheet == nil)
                await replacement.deliver([], finished: true)
                replacement.finish()
                await replacementTask.value
                #expect(fixture.history.current == replacement.url)
                #expect(!fixture.browser.status.stringValue.lowercased().contains("loading"))
            }
        }

        @Test(arguments: [true, false])
        func cancelledNavigationFromHomeDoesNotInferFolder(primary: Bool) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                if let pane = fixture.pane { pane.navigate(.home) }
                let retained = CancellationRetainedState(fixture)
                let task = try fixture.navigate(fixture.root)
                let request = await fixture.reader.next()
                task.cancel()
                request.finish()
                await task.value
                #expect(fixture.browser.detailsTagActionEpoch == nil)
                #expect(CancellationRetainedState(fixture) == retained)
                #expect(fixture.history.location == .home)
                #expect(fixture.watcher == nil)
                #expect(fixture.reads == 1)
                #expect(!fixture.browser.status.stringValue.lowercased().contains("loading"))
                #expect(fixture.errors == 0)
                #expect(fixture.controller?.window?.attachedSheet == nil)
            }
        }

        @Test(arguments: [true, false], [false, true])
        func stoppedOrClosedOwnerCannotRestart(primary: Bool, close: Bool) async throws {
            try await withListingCancellationFixture(primary: primary) { fixture in
                try await fixture.accept(fixture.root)
                let task = try fixture.navigate(fixture.root.appendingPathComponent("pending"))
                let request = await fixture.reader.next()
                if close, let pane = fixture.pane { pane.closePane() } else { fixture.stop() }
                let stopped = CancellationRetainedState(fixture)
                let status = fixture.browser.status.stringValue
                await request.deliver([fixture.entry(request.url, "late.txt")], finished: true)
                request.finish(CancellationError())
                await task.value
                #expect(CancellationRetainedState(fixture) == stopped)
                #expect(fixture.browser.status.stringValue == status)
                #expect(fixture.watcher == nil)
                #expect(fixture.reads == 2)
                #expect(fixture.errors == 0)
                #expect(fixture.controller?.window?.attachedSheet == nil)
            }
        }
    }
}
