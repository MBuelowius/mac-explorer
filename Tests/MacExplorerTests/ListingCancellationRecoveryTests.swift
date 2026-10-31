import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private final class ListingCancellationFixture {
    let root: URL
    let defaults: UserDefaults
    let application: ExplorerApp
    let reader = ControlledWidthListing()
    private(set) var reads = 0
    private let suite: String
    private let previousDelegate: (any NSApplicationDelegate)?
    private let preferences: [(String, Any?)]
    var controller: ExplorerWindow?
    var pane: CompanionPane?
    var tasks: [Task<Void, Never>] = []
    var errors = 0

    init(primary: Bool) throws {
        suite = "ListingCancellation-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        root = try AppKitWindowTests.temporaryRoot(suite)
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
        application = ExplorerApp(operations: FileOperations(journal: root.appendingPathComponent("operations.json")))
        NSApp.delegate = application
        if primary {
            let controller = ExplorerWindow(layoutDefaults: defaults, gitReader: { _ in nil }, standardLocations: { [] })
            self.controller = controller
            controller.window?.isReleasedWhenClosed = false
            controller.readDirectory = operation
            controller.address.readFolders = { _, _ in [] }
            application.controllers = [controller]
        } else {
            let pane = CompanionPane(standardLocations: { [] })
            self.pane = pane
            pane.readDirectory = operation
            pane.address.readFolders = { _, _ in [] }
            pane.gitReader = { _ in nil }
            pane.isDetailsTagOwnerCurrent = { true }
            pane.columnSettings = { [defaults] in ExplorerSettingsValues(defaults: defaults) }
            pane.reportError = { [weak self] _ in self?.errors += 1 }
        }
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

    func capture() throws -> Task<Void, Never> {
        let task = try #require(pane?.task ?? controller?.listingTask)
        tasks.append(task)
        return task
    }

    func refresh() throws -> Task<Void, Never> {
        if let pane { pane.refresh() } else { controller!.refresh(nil) }
        return try capture()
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
                         kind: "Text", typeIdentifier: "public.plain-text", tags: [])
    }

    func accept(_ folder: URL) async throws {
        let task = try navigate(folder)
        let request = await reader.next()
        await request.deliver([entry(folder, "retained.txt")], finished: true)
        request.finish()
        await task.value
        await (pane?.gitTask ?? controller?.gitTask)?.value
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
        stop()
        pane?.closePane()
        address.cancelPendingWork()
        controller?.headerTabs.stopTracking()
        for task in tasks { task.cancel() }
        reader.cancelAll()
        for task in tasks { await task.value }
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
        do { try FileManager.default.removeItem(at: root) }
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
private func withListingCancellationFixture(primary: Bool,
    _ body: @MainActor (ListingCancellationFixture) async throws -> Void) async throws {
    var fixture: ListingCancellationFixture? = try autoreleasepool { try ListingCancellationFixture(primary: primary) }
    weak var weakFixture = fixture
    weak var weakController = fixture?.controller
    weak var weakPane = fixture?.pane
    do { try await body(fixture!) }
    catch {
        await fixture!.cleanup()
        fixture = nil
        #expect(weakFixture == nil)
        #expect(weakController == nil)
        #expect(weakPane == nil)
        throw error
    }
    await fixture!.cleanup()
    fixture = nil
    #expect(weakFixture == nil)
    #expect(weakController == nil)
    #expect(weakPane == nil)
}

extension AppKitWindowTests {
    @Suite(.timeLimit(.minutes(1))) @MainActor
    struct ListingCancellationRecoveryTests {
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
                #expect(!fixture.metadataActivationAvailable())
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
                let accepted = CancellationRetainedState(fixture)
                task.cancel()
                await request.deliver([fixture.entry(destination, "late.txt")], finished: true)
                switch outcome {
                case 0: request.finish(CancellationError())
                case 1: request.finish()
                default: request.finish(POSIXError(.EIO))
                }
                await task.value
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
