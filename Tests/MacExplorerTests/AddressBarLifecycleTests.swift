import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

private enum AddressBarReadError: LocalizedError {
    case delayed
    var errorDescription: String? { "Delayed folder read failed" }
}

@MainActor
private final class HeldAddressBarFolders {
    struct Request {
        let id: Int
        let folder: URL
        let showHidden: Bool
    }

    private(set) var requests: [Request] = []
    private var pending: [Int: CheckedContinuation<[URL], Error>] = [:]
    private var waiting: (count: Int, continuation: CheckedContinuation<Void, Error>)?
    private var finished = false

    func read(_ folder: URL, showHidden: Bool) async throws -> [URL] {
        guard !finished else { throw CancellationError() }
        let request = Request(id: requests.count, folder: folder, showHidden: showHidden)
        // Model a filesystem read that can finish after its caller cancels.
        return try await withCheckedThrowingContinuation { continuation in
            pending[request.id] = continuation
            requests.append(request)
            if let waiting, requests.count >= waiting.count {
                self.waiting = nil
                waiting.continuation.resume()
            }
        }
    }

    func waitForRequests(_ count: Int) async throws {
        try Task.checkCancellation()
        if requests.count >= count { return }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                precondition(waiting == nil)
                waiting = (count, continuation)
            }
        } onCancel: {
            Task { @MainActor in
                let continuation = self.waiting?.continuation
                self.waiting = nil
                continuation?.resume(throwing: CancellationError())
            }
        }
    }

    func complete(_ requests: [Request], failing: Bool, childName: String = "Late child") {
        for request in requests {
            let continuation = pending.removeValue(forKey: request.id)!
            if failing { continuation.resume(throwing: AddressBarReadError.delayed) }
            else { continuation.resume(returning: [request.folder.appendingPathComponent(childName, isDirectory: true)]) }
        }
    }

    func finish() {
        finished = true
        let continuations = Array(pending.values)
        pending = [:]
        for continuation in continuations { continuation.resume(throwing: CancellationError()) }
        let continuation = waiting?.continuation
        waiting = nil
        continuation?.resume(throwing: CancellationError())
    }
}

@MainActor
private final class AddressBarLifecycleFixture {
    let delegate: ExplorerApp
    let reader = HeldAddressBarFolders()
    let defaults: UserDefaults
    private let suite: String
    private let previousDelegate: (any NSApplicationDelegate)?
    private let preferences: [(String, Any?)]
    private var addresses: [AddressBar] = []
    private var tasks: [Task<Void, Never>] = []
    private var recoveryRoots: [URL] = []
    var controllers: [ExplorerWindow] = []
    var panes: [CompanionPane] = []
    private(set) var standardLocationRequests = 0

    init() throws {
        let application = NSApplication.shared
        let suite = "AddressBarLifecycle-\(UUID().uuidString)"
        self.suite = suite
        previousDelegate = application.delegate
        let standardKeys = [
            "tabs", "favorites", "recent", "recentFolders",
            "home.widgets.hidden", "home.widgets.order", "sidebar.sections.hidden", "sidebar.sections.order",
            "tagNames", "tagColors", "adaptiveLayout", "adaptiveFolderLayouts"
        ]
        preferences = standardKeys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(false, forKey: "rememberFolderLayout")
        UserDefaults.standard.set([String](), forKey: "favorites")
        UserDefaults.standard.set([String](), forKey: "recent")
        UserDefaults.standard.set([String](), forKey: "recentFolders")
        UserDefaults.standard.set([String](), forKey: "tagNames")
        UserDefaults.standard.set([String: Int](), forKey: "tagColors")
        UserDefaults.standard.set(false, forKey: "adaptiveLayout")
        UserDefaults.standard.set([String: Bool](), forKey: "adaptiveFolderLayouts")
        UserDefaults.standard.set(["Cloud Drives", "Locations", "Devices and Drives", "Recent Files"], forKey: "home.widgets.hidden")
        UserDefaults.standard.set([String](), forKey: "home.widgets.order")
        UserDefaults.standard.set(["Useful Locations", "Cloud Drives", "Locations", "Tags"], forKey: "sidebar.sections.hidden")
        UserDefaults.standard.set([String](), forKey: "sidebar.sections.order")
        delegate = ExplorerApp()
        do {
            try #require(delegate.favorites.isEmpty)
            try #require(delegate.recent.isEmpty)
            try #require(delegate.recentFolders.isEmpty)
            try #require(delegate.cloudDrives.isEmpty)
            try #require(delegate.volumes.isEmpty)
        } catch {
            for (key, value) in preferences { UserDefaults.standard.set(value, forKey: key) }
            defaults.removePersistentDomain(forName: suite)
            throw error
        }
        application.delegate = delegate
    }

    func window() -> ExplorerWindow {
        // Empty providers avoid standard-location existence/icon probes in both Home and the sidebar.
        // AppKit resources and title/icon lookups for root and synthetic breadcrumb URLs still use OS APIs.
        let controller = ExplorerWindow(layoutDefaults: defaults, standardLocations: { [unowned self] in
            self.standardLocationRequests += 1
            return []
        })
        controllers.append(controller)
        return controller
    }

    func attach(_ address: AddressBar) {
        address.readFolders = { [reader] folder, showHidden in
            try await reader.read(folder, showHidden: showHidden)
        }
        addresses.append(address)
    }

    func recoveryRoot() throws -> URL {
        let root = try AppKitWindowTests.temporaryRoot("AddressBarRecovery-\(UUID().uuidString)")
        recoveryRoots.append(root)
        return root
    }

    @discardableResult
    func captureTasks() -> [Task<Void, Never>] {
        let pending = addresses.flatMap { Array($0.folderTasks.values) }
            + controllers.flatMap { [$0.listingTask, $0.gitTask, $0.companion?.gitTask, $0.companion?.task].compactMap { $0 } }
            + panes.flatMap { [$0.task, $0.gitTask].compactMap { $0 } }
        tasks.append(contentsOf: pending)
        return pending
    }

    func cleanup() async {
        NSApp.delegate = delegate
        captureTasks()
        for address in addresses { address.cancelPendingWork() }
        for pane in panes { pane.stop() }
        for controller in controllers {
            controller.showHome()
            controller.companion?.stop()
            controller.headerTabs.stopTracking()
            if let window = controller.window {
                for sheet in window.sheets { window.endSheet(sheet) }
            }
            controller.window?.delegate = nil
            controller.close()
        }
        reader.finish()
        for task in tasks { await task.value }
        for root in recoveryRoots {
            do { try FileManager.default.removeItem(at: root) }
            catch { Issue.record(error) }
        }
        NSApp.delegate = previousDelegate
        for (key, value) in preferences { UserDefaults.standard.set(value, forKey: key) }
        defaults.removePersistentDomain(forName: suite)
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
private struct AddressBarWatcherOwner {
    let pane: CompanionPane?
    let controller: ExplorerWindow?

    init(window: Bool, fixture: AddressBarLifecycleFixture) {
        if window {
            controller = fixture.window()
            pane = nil
        } else {
            let pane = CompanionPane()
            fixture.panes.append(pane)
            self.pane = pane
            controller = nil
        }
        fixture.attach(address)
    }

    var address: AddressBar { pane?.address ?? controller!.address }
    var browser: FileBrowser { pane?.browser ?? controller!.browser }

    func callback(for url: URL, refresh: @escaping @MainActor () -> Void) -> @MainActor () -> Task<Void, Never> {
        if let pane { return pane.watcherRefreshCallback(for: url, refresh: refresh) }
        return controller!.watcherRefreshCallback(for: url, refresh: refresh)
    }

    func advanceRequest(to url: URL) {
        if let pane { _ = pane.beginListingRequest(for: url) }
        else { _ = controller!.beginListingRequest(for: url) }
    }

    func stop() {
        if let pane { pane.stop() }
        else { controller!.close() }
    }
}

@MainActor
private func withAddressBarLifecycleFixture(_ body: (AddressBarLifecycleFixture) async throws -> Void) async throws {
    let fixture = try AddressBarLifecycleFixture()
    do { try await body(fixture) }
    catch { await fixture.cleanup(); throw error }
    await fixture.cleanup()
}

@MainActor
private func addressBarFolderMenu(_ address: AddressBar, folder: URL) throws -> NSMenu {
    var pending: [NSView] = [address]
    while let view = pending.popLast() {
        pending.append(contentsOf: view.subviews)
        if let popup = view as? NSPopUpButton, let menu = popup.menu,
           menu.items.first?.representedObject as? URL == folder { return menu }
    }
    throw CocoaError(.fileNoSuchFile)
}

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct AddressBarLifecycleTests {
    @Test(arguments: ["home", "scopedTag", "differentFolder", "descendant", "sameFolder"])
    func retiredSubfolderMenuCannotRestartReadsAfterRebuild(_ destination: String) async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let address = AddressBar(frame: .zero)
            fixture.attach(address)
            let first = URL(fileURLWithPath: "/address-lifecycle/menu-owner/first", isDirectory: true)
            let other = URL(fileURLWithPath: "/address-lifecycle/menu-owner/other", isDirectory: true)
            address.current = first
            let initialTasks = fixture.captureTasks()
            let retiredMenu = try addressBarFolderMenu(address, folder: first)
            let retiredItems = retiredMenu.items.map { ObjectIdentifier($0) }
            try await fixture.reader.waitForRequests(2)
            address.cancelPendingWork()
            fixture.reader.complete(fixture.reader.requests, failing: false)
            for task in initialTasks { await task.value }

            if destination == "sameFolder" {
                address.current = other
                let intermediateTasks = fixture.captureTasks()
                try await fixture.reader.waitForRequests(4)
                address.cancelPendingWork()
                fixture.reader.complete(Array(fixture.reader.requests.dropFirst(2)), failing: false)
                for task in intermediateTasks { await task.value }
            }

            let requestsBeforeRebuild = fixture.reader.requests.count
            switch destination {
            case "home": address.display(.home)
            case "scopedTag": address.display(.scopedTag(try ScopedTagLocation(tag: "Owned menu", roots: [first])))
            case "descendant": address.current = first.appendingPathComponent("child/grandchild", isDirectory: true)
            case "sameFolder": address.current = first
            default: address.current = other
            }
            let currentTasks = fixture.captureTasks()
            if !currentTasks.isEmpty {
                try await fixture.reader.waitForRequests(requestsBeforeRebuild + currentTasks.count)
                fixture.reader.complete(Array(fixture.reader.requests.dropFirst(requestsBeforeRebuild)), failing: false, childName: "Current child")
                for task in currentTasks { await task.value }
            }
            let current = address.current
            let scope = address.scopedTag
            let currentMenu = try current.map { try addressBarFolderMenu(address, folder: $0) }
            let currentItems = currentMenu?.items.map { ObjectIdentifier($0) }
            #expect(currentMenu !== retiredMenu)
            #expect(address.folderTasks.isEmpty)
            let requestCount = fixture.reader.requests.count

            address.menuNeedsUpdate(retiredMenu)
            let callbackTasks = fixture.captureTasks()
            #expect(address.folderTasks.isEmpty)
            #expect(retiredMenu.items.map { ObjectIdentifier($0) } == retiredItems)
            #expect(currentMenu?.items.map { ObjectIdentifier($0) } == currentItems)
            #expect(address.current == current)
            #expect(address.scopedTag == scope)
            if !callbackTasks.isEmpty {
                try await fixture.reader.waitForRequests(requestCount + callbackTasks.count)
            }
            #expect(fixture.reader.requests.count == requestCount)
            address.cancelPendingWork()
            fixture.reader.finish()
            for task in callbackTasks { await task.value }
            #expect(retiredMenu.items.map { ObjectIdentifier($0) } == retiredItems)
            #expect(currentMenu?.items.map { ObjectIdentifier($0) } == currentItems)
        }
    }

    @Test(arguments: [false, true])
    func currentBreadcrumbMenuRefreshesAfterRebuild(_ parent: Bool) async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let address = AddressBar(frame: .zero)
            fixture.attach(address)
            let first = URL(fileURLWithPath: "/address-lifecycle/current-menu/first", isDirectory: true)
            let current = URL(fileURLWithPath: "/address-lifecycle/current-menu/second", isDirectory: true)
            address.current = first
            let initialTasks = fixture.captureTasks()
            try await fixture.reader.waitForRequests(2)
            address.cancelPendingWork()
            fixture.reader.complete(fixture.reader.requests, failing: false)
            for task in initialTasks { await task.value }
            address.current = current
            let rebuiltTasks = fixture.captureTasks()
            try await fixture.reader.waitForRequests(4)
            fixture.reader.complete(Array(fixture.reader.requests.dropFirst(2)), failing: false, childName: "Cached child")
            for task in rebuiltTasks { await task.value }
            let folder = parent ? current.deletingLastPathComponent() : current
            let menu = try addressBarFolderMenu(address, folder: folder)

            address.menuNeedsUpdate(menu)
            let refreshTasks = fixture.captureTasks()
            #expect(address.folderTasks.count == 1)
            #expect(address.folderTasks[folder] != nil)
            #expect(menu.items.contains { $0.title == "Cached child" })
            try await fixture.reader.waitForRequests(5)
            #expect(fixture.reader.requests.last?.folder == folder)
            fixture.reader.complete(Array(fixture.reader.requests.dropFirst(4)), failing: false, childName: "Refreshed child")
            fixture.reader.finish()
            for task in refreshTasks { await task.value }
            #expect(address.folderTasks.isEmpty)
            #expect(address.current == current)
            #expect(menu === (try addressBarFolderMenu(address, folder: folder)))
            #expect(menu.items.contains { $0.title == "Refreshed child" })
            #expect(!menu.items.contains { $0.title == "Cached child" })
        }
    }

    @Test(arguments: [false, true])
    func cancellationRejectsDelayedSuccessAndErrorWithoutAnApplicationDelegate(_ failing: Bool) async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let address = AddressBar(frame: .zero)
            fixture.attach(address)
            let folder = URL(fileURLWithPath: "/address-lifecycle/parent/current", isDirectory: true)
            address.current = folder
            try await fixture.reader.waitForRequests(2)
            let requests = fixture.reader.requests
            #expect(requests.allSatisfy { !$0.showHidden })
            let tasks = fixture.captureTasks()
            let menu = try addressBarFolderMenu(address, folder: folder)
            let items = menu.items.map { ObjectIdentifier($0) }
            address.editor.isHidden = false
            address.editor.stringValue = "Unsubmitted path"

            address.cancelPendingWork()
            address.cancelPendingWork()
            #expect(tasks.allSatisfy { $0.isCancelled })
            #expect(address.folderTasks.isEmpty)
            #expect(address.current == folder)
            #expect(!address.editor.isHidden)
            #expect(address.editor.stringValue == "Unsubmitted path")
            NSApp.delegate = nil
            fixture.reader.complete(requests, failing: failing)
            for task in tasks { await task.value }
            #expect(menu.items.map { ObjectIdentifier($0) } == items)
            #expect(address.folderTasks.isEmpty)

            NSApp.delegate = fixture.delegate
            address.menuNeedsUpdate(menu)
            #expect(menu.items.contains { $0.title == "Loading folders…" })
            #expect(!menu.items.contains { $0.title.hasPrefix("Cannot read folders:") })
            try await fixture.reader.waitForRequests(3)
            let restarted = fixture.captureTasks()
            fixture.reader.complete(Array(fixture.reader.requests.dropFirst(2)), failing: false, childName: "Restarted child")
            for task in restarted { await task.value }
            #expect(menu.items.contains { $0.title == "Restarted child" })
            #expect(!menu.items.contains { $0.title == "Late child" })
        }
    }

    @Test func cancellationPreservesAcceptedFolderCacheAndBreadcrumbMenus() async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let address = AddressBar(frame: .zero)
            fixture.attach(address)
            let folder = URL(fileURLWithPath: "/address-lifecycle/cached/current", isDirectory: true)
            address.current = folder
            try await fixture.reader.waitForRequests(2)
            let tasks = fixture.captureTasks()
            fixture.reader.complete(fixture.reader.requests, failing: false, childName: "Cached child")
            for task in tasks { await task.value }
            let menu = try addressBarFolderMenu(address, folder: folder)
            let items = menu.items.map { ObjectIdentifier($0) }

            address.cancelPendingWork()
            #expect(address.current == folder)
            #expect(menu === (try addressBarFolderMenu(address, folder: folder)))
            #expect(menu.items.map { ObjectIdentifier($0) } == items)
            address.menuNeedsUpdate(menu)
            #expect(menu.items.contains { $0.title == "Cached child" })
            #expect(!menu.items.contains { $0.title == "Loading folders…" })
        }
    }

    @Test(arguments: [false, true], [false, true])
    func sameFolderReplacementRejectsPriorResultsInEitherCompletionOrder(_ failing: Bool, _ replacementFinishesFirst: Bool) async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let address = AddressBar(frame: .zero)
            fixture.attach(address)
            let folder = URL(fileURLWithPath: "/address-lifecycle/replacement/current", isDirectory: true)
            address.current = folder
            try await fixture.reader.waitForRequests(2)
            let oldRequests = fixture.reader.requests
            let oldTasks = fixture.captureTasks()
            let menu = try addressBarFolderMenu(address, folder: folder)
            address.cancelPendingWork()
            address.menuNeedsUpdate(menu)
            try await fixture.reader.waitForRequests(3)
            let replacementRequests = Array(fixture.reader.requests.dropFirst(2))
            let replacementTasks = fixture.captureTasks()

            if replacementFinishesFirst {
                fixture.reader.complete(replacementRequests, failing: false, childName: "Replacement child")
                for task in replacementTasks { await task.value }
            }
            fixture.reader.complete(oldRequests, failing: failing)
            for task in oldTasks { await task.value }
            if !replacementFinishesFirst {
                #expect(address.folderTasks.count == 1)
                #expect(address.folderTasks[folder]?.isCancelled == false)
                address.menuNeedsUpdate(menu)
                #expect(address.folderTasks.count == 1)
                fixture.reader.complete(replacementRequests, failing: false, childName: "Replacement child")
                for task in replacementTasks { await task.value }
            }
            #expect(address.folderTasks.isEmpty)
            #expect(menu.items.contains { $0.title == "Replacement child" })
            #expect(!menu.items.contains { $0.title == "Late child" || $0.title.hasPrefix("Cannot read folders:") })
        }
    }

    @Test(arguments: [false, true])
    func changingCurrentFolderAndReturningRejectsTheOriginalRead(_ failing: Bool) async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let address = AddressBar(frame: .zero)
            fixture.attach(address)
            let first = URL(fileURLWithPath: "/address-lifecycle/first/current", isDirectory: true)
            let second = URL(fileURLWithPath: "/address-lifecycle/second/current", isDirectory: true)
            address.current = first
            try await fixture.reader.waitForRequests(2)
            let firstMenu = try addressBarFolderMenu(address, folder: first)
            let firstItems = firstMenu.items.map { ObjectIdentifier($0) }
            var oldTasks = fixture.captureTasks()
            address.current = second
            try await fixture.reader.waitForRequests(4)
            oldTasks.append(contentsOf: fixture.captureTasks())
            address.current = first
            try await fixture.reader.waitForRequests(6)
            let currentTasks = fixture.captureTasks()
            let currentMenu = try addressBarFolderMenu(address, folder: first)
            #expect(currentMenu !== firstMenu)
            #expect(oldTasks.allSatisfy { $0.isCancelled })

            fixture.reader.complete(Array(fixture.reader.requests.prefix(4)), failing: failing)
            for task in oldTasks { await task.value }
            #expect(address.folderTasks.count == 2)
            #expect(firstMenu.items.map { ObjectIdentifier($0) } == firstItems)
            #expect(currentMenu.items.contains { $0.title == "Loading folders…" })
            fixture.reader.complete(Array(fixture.reader.requests.dropFirst(4)), failing: false, childName: "Current child")
            for task in currentTasks { await task.value }
            #expect(address.current == first)
            #expect(currentMenu.items.contains { $0.title == "Current child" })
            #expect(!currentMenu.items.contains { $0.title == "Late child" || $0.title.hasPrefix("Cannot read folders:") })
        }
    }

    @Test(arguments: [false, true])
    func companionStopCancelsFolderReadsAndAllowsAnotherRequest(_ failing: Bool) async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let pane = CompanionPane()
            fixture.panes.append(pane)
            fixture.attach(pane.address)
            let folder = URL(fileURLWithPath: "/address-lifecycle/companion/current", isDirectory: true)
            pane.address.current = folder
            try await fixture.reader.waitForRequests(2)
            let tasks = fixture.captureTasks()
            let menu = try addressBarFolderMenu(pane.address, folder: folder)
            let items = menu.items.map { ObjectIdentifier($0) }

            pane.stop()
            #expect(tasks.allSatisfy { $0.isCancelled })
            #expect(pane.address.current == folder)
            NSApp.delegate = nil
            fixture.reader.complete(fixture.reader.requests, failing: failing)
            for task in tasks { await task.value }
            #expect(menu.items.map { ObjectIdentifier($0) } == items)
            NSApp.delegate = fixture.delegate
            pane.address.current = folder
            pane.address.menuNeedsUpdate(menu)
            try await fixture.reader.waitForRequests(3)
            let restarted = fixture.captureTasks()
            fixture.reader.complete(Array(fixture.reader.requests.dropFirst(2)), failing: false, childName: "Restarted companion child")
            for task in restarted { await task.value }
            #expect(menu.items.contains { $0.title == "Restarted companion child" })
        }
    }

    @Test(arguments: [false, true])
    func windowCloseCancelsPrimaryAndCompanionFolderReads(_ failing: Bool) async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let controller = fixture.window()
            fixture.attach(controller.address)
            let pane = CompanionPane()
            controller.companion = pane
            fixture.attach(pane.address)
            let primary = URL(fileURLWithPath: "/address-lifecycle/window/primary", isDirectory: true)
            let secondary = URL(fileURLWithPath: "/address-lifecycle/window/secondary", isDirectory: true)
            controller.address.current = primary
            pane.address.current = secondary
            try await fixture.reader.waitForRequests(4)
            let tasks = fixture.captureTasks()
            let primaryMenu = try addressBarFolderMenu(controller.address, folder: primary)
            let secondaryMenu = try addressBarFolderMenu(pane.address, folder: secondary)
            let primaryItems = primaryMenu.items.map { ObjectIdentifier($0) }
            let secondaryItems = secondaryMenu.items.map { ObjectIdentifier($0) }
            let window = try #require(controller.window)
            window.isReleasedWhenClosed = false
            var refreshes = 0
            let primaryCallback = controller.watcherRefreshCallback(for: primary) {
                refreshes += 1
                controller.address.menuNeedsUpdate(primaryMenu)
            }
            let secondaryCallback = pane.watcherRefreshCallback(for: secondary) {
                refreshes += 1
                pane.address.menuNeedsUpdate(secondaryMenu)
            }
            let primaryQueued = primaryCallback()
            let secondaryQueued = secondaryCallback()

            controller.close()
            #expect(tasks.allSatisfy { $0.isCancelled })
            #expect(controller.address.folderTasks.isEmpty)
            #expect(pane.address.folderTasks.isEmpty)
            #expect(controller.address.current == primary)
            #expect(pane.address.current == secondary)
            NSApp.delegate = nil
            fixture.reader.complete(fixture.reader.requests, failing: failing)
            await primaryQueued.value
            await secondaryQueued.value
            for task in tasks { await task.value }
            #expect(refreshes == 0)
            #expect(fixture.reader.requests.count == 4)
            #expect(primaryMenu.items.map { ObjectIdentifier($0) } == primaryItems)
            #expect(secondaryMenu.items.map { ObjectIdentifier($0) } == secondaryItems)
        }
    }

    @Test(arguments: [false, true], [false, true])
    func stoppedOwnersRejectWatcherCallbacksQueuedBeforeOrAfterShutdown(_ window: Bool, _ stopBeforeQueue: Bool) async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let owner = AddressBarWatcherOwner(window: window, fixture: fixture)
            let folder = URL(fileURLWithPath: "/address-lifecycle/watcher/current", isDirectory: true)
            owner.address.current = folder
            try await fixture.reader.waitForRequests(2)
            let pending = fixture.captureTasks()
            let menu = try addressBarFolderMenu(owner.address, folder: folder)
            let items = menu.items.map { ObjectIdentifier($0) }
            let status = owner.browser.status.stringValue
            var refreshes = 0
            let callback = owner.callback(for: folder) {
                refreshes += 1
                owner.browser.status.stringValue = "Watcher refreshed"
                owner.address.menuNeedsUpdate(menu)
            }

            if stopBeforeQueue { owner.stop() }
            let queued = callback()
            if !stopBeforeQueue { owner.stop() }
            fixture.reader.complete(fixture.reader.requests, failing: false)
            await queued.value
            for task in pending { await task.value }

            #expect(refreshes == 0)
            #expect(fixture.reader.requests.count == 2)
            #expect(owner.address.folderTasks.isEmpty)
            #expect(menu.items.map { ObjectIdentifier($0) } == items)
            #expect(owner.browser.status.stringValue == status)
            #expect(NSApp.delegate === fixture.delegate)
        }
    }

    @Test(arguments: [false, true])
    func watcherRejectsQueuedPriorRequestsButAcceptsRepeatedCurrentRequests(_ window: Bool) async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let owner = AddressBarWatcherOwner(window: window, fixture: fixture)
            let folder = URL(fileURLWithPath: "/address-lifecycle/watcher/current", isDirectory: true)
            owner.address.current = folder
            try await fixture.reader.waitForRequests(2)
            let pending = fixture.captureTasks()
            owner.address.cancelPendingWork()
            let menu = try addressBarFolderMenu(owner.address, folder: folder)
            var refreshes = 0
            let callback = owner.callback(for: folder) {
                refreshes += 1
                owner.browser.status.stringValue = "Watcher refresh \(refreshes)"
                owner.address.menuNeedsUpdate(menu)
            }

            let stale = callback()
            owner.advanceRequest(to: folder)
            await stale.value
            #expect(refreshes == 0)
            #expect(owner.address.folderTasks.isEmpty)
            #expect(fixture.reader.requests.count == 2)

            // The same installed watcher must work with the next listing request.
            await callback().value
            try #require(refreshes == 1)
            try #require(owner.address.folderTasks[folder] != nil)
            try await fixture.reader.waitForRequests(3)
            let current = fixture.captureTasks()
            fixture.reader.complete(Array(fixture.reader.requests.prefix(2)), failing: false)
            for task in pending { await task.value }
            fixture.reader.complete(Array(fixture.reader.requests.dropFirst(2)), failing: false, childName: "Current watcher child")
            for task in current { await task.value }
            #expect(refreshes == 1)
            #expect(menu.items.contains { $0.title == "Current watcher child" })

            owner.advanceRequest(to: folder)
            await callback().value
            try #require(refreshes == 2)
            try #require(owner.address.folderTasks[folder] != nil)
            try await fixture.reader.waitForRequests(4)
            let repeated = fixture.captureTasks()
            fixture.reader.complete(Array(fixture.reader.requests.dropFirst(3)), failing: false, childName: "Repeated watcher child")
            for task in repeated { await task.value }
            #expect(refreshes == 2)
            #expect(owner.browser.status.stringValue == "Watcher refresh 2")
            #expect(fixture.reader.requests.count == 4)
            #expect(menu.items.contains { $0.title == "Repeated watcher child" })
        }
    }

    @Test(arguments: [false, true])
    func replacedWatcherCannotRefreshANewRegistrationAfterStop(_ window: Bool) async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let owner = AddressBarWatcherOwner(window: window, fixture: fixture)
            let folder = URL(fileURLWithPath: "/address-lifecycle/watcher/current", isDirectory: true)
            var oldRefreshes = 0
            var currentRefreshes = 0
            let old = owner.callback(for: folder) { oldRefreshes += 1 }
            let queued = old()
            owner.stop()
            owner.advanceRequest(to: folder)
            let current = owner.callback(for: folder) { currentRefreshes += 1 }
            await queued.value
            await old().value
            await current().value
            #expect(oldRefreshes == 0)
            #expect(currentRefreshes == 1)

            let prior = current()
            let replacement = owner.callback(for: folder) { currentRefreshes += 1 }
            await prior.value
            await current().value
            await replacement().value
            #expect(currentRefreshes == 2)
        }
    }

    @Test func homeAndSidebarUseOnlyTheSuppliedStandardLocations() async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let controller = fixture.window()
            #expect(fixture.standardLocationRequests >= 2)
            #expect(controller.browser.showingHome)
            #expect(fixture.delegate.favorites.isEmpty)
            #expect(fixture.delegate.recent.isEmpty)
            #expect(fixture.delegate.recentFolders.isEmpty)
            #expect(fixture.delegate.cloudDrives.isEmpty)
            #expect(fixture.delegate.volumes.isEmpty)
            let calls = fixture.standardLocationRequests
            controller.browser.home.update(application: fixture.delegate)
            #expect(fixture.standardLocationRequests == calls + 1)
            controller.sidebar.reload()
            #expect(fixture.standardLocationRequests == calls + 2)
        }
    }

    @Test(arguments: [false, true])
    func navigationRejectsOldLocationEventsBeforeAReplacementWatcherExists(_ window: Bool) async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let owner = AddressBarWatcherOwner(window: window, fixture: fixture)
            let first = URL(fileURLWithPath: "/address-lifecycle/watcher/first", isDirectory: true)
            let second = URL(fileURLWithPath: "/address-lifecycle/watcher/second", isDirectory: true)
            var refreshes = 0
            let old = owner.callback(for: first) { refreshes += 1 }
            let queued = old()
            owner.advanceRequest(to: second)
            await queued.value
            await old().value
            #expect(refreshes == 0)
            let current = owner.callback(for: second) { refreshes += 1 }
            await current().value
            #expect(refreshes == 1)
        }
    }

    @Test(arguments: [false, true])
    func failedNavigationRecoversTheRetainedFoldersActualWatcher(_ window: Bool) async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let root = try fixture.recoveryRoot()
            let folder = root.appendingPathComponent("A", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let file = folder.appendingPathComponent("keep.txt")
            try Data("fixture".utf8).write(to: file)
            // A missing B fails before the first snapshot, independent of permissions or ACLs.
            let missing = root.appendingPathComponent("B", isDirectory: true)
            let owner = AddressBarWatcherOwner(window: window, fixture: fixture)
            owner.browser.viewMode = .details
            var options = BrowseOptions()
            options.query = "keep"
            options.recursive = true
            options.kind = .documents
            options.modifiedWithinDays = 7
            if let pane = owner.pane {
                pane.options = options
                pane.navigate(folder, refresh: true)
            } else {
                owner.controller!.options = options
                owner.controller!.navigate(folder, refresh: true)
            }
            let accepted = try #require(owner.pane?.task ?? owner.controller?.listingTask)
            fixture.captureTasks()
            await accepted.value
            fixture.captureTasks()
            let installed = try #require(owner.pane?.watcherInstallation ?? owner.controller?.watcherInstallation)
            #expect(installed.location == folder.standardizedFileURL)
            try #require(owner.browser.entries.map(\.url) == [file])
            owner.browser.select(urls: [file])
            let entries = owner.browser.entries
            let selected = owner.browser.selected
            let history = owner.controller?.history
            let back = owner.address.historyMenu(in: .back).items.map(\.toolTip)
            let forward = owner.address.historyMenu(in: .forward).items.map(\.toolTip)
            var views = [owner.pane?.view ?? owner.browser.view]
            var searchField = owner.controller?.search.searchField
            while searchField == nil, let view = views.popLast() {
                searchField = view as? PaneSearchField
                views.append(contentsOf: view.subviews)
            }
            let search = try #require(searchField)
            #expect(search.stringValue == options.query)

            let queuedBeforeFailure = installed.callback()
            if let pane = owner.pane { pane.navigate(missing) }
            else { owner.controller!.navigate(missing) }
            #expect((owner.pane?.watcherInstallation ?? owner.controller?.watcherInstallation) == nil)
            let failed = try #require(owner.pane?.task ?? owner.controller?.listingTask)
            fixture.captureTasks()
            await queuedBeforeFailure.value
            await failed.value
            let recovered = try #require(owner.pane?.watcherInstallation ?? owner.controller?.watcherInstallation)
            #expect(recovered.location == folder.standardizedFileURL)
            #expect(recovered.generation != installed.generation)
            #expect(owner.address.current == folder)
            #expect((owner.pane?.location ?? owner.controller?.history.current) == folder)
            #expect(owner.controller?.history == history)
            #expect(owner.address.historyMenu(in: .back).items.map(\.toolTip) == back)
            #expect(owner.address.historyMenu(in: .forward).items.map(\.toolTip) == forward)
            #expect((owner.pane?.options ?? owner.controller!.options) == options)
            #expect(search.stringValue == options.query)
            #expect(owner.browser.entries == entries)
            #expect(owner.browser.selected == selected)
            let errorStatus = owner.browser.status.stringValue
            #expect(!errorStatus.hasPrefix("Loading"))
            await installed.callback().value
            #expect(owner.browser.status.stringValue == errorStatus)
            #expect(!failed.isCancelled)
            if let window = owner.controller?.window {
                for sheet in window.sheets { window.endSheet(sheet) }
            }

            // Assert a real resumed source, then invoke its installed production callback.
            // No filesystem writes occur while watched: native event delivery is outside this fixture.
            await recovered.callback().value
            #expect(failed.isCancelled)
            let refreshed = try #require(owner.pane?.task ?? owner.controller?.listingTask)
            fixture.captureTasks()
            await refreshed.value
            fixture.captureTasks()
            #expect(owner.browser.status.stringValue != errorStatus)
            #expect(owner.address.current == folder)
            #expect(owner.controller?.history == history)
            #expect(owner.browser.entries == entries)
            #expect(owner.browser.selected == selected)
            #expect((owner.pane?.options ?? owner.controller!.options) == options)
            let active = try #require(owner.pane?.watcherInstallation ?? owner.controller?.watcherInstallation)
            #expect(active.location == folder.standardizedFileURL)

            let queuedBeforeStop = active.callback()
            owner.stop()
            let stoppedStatus = owner.browser.status.stringValue
            await queuedBeforeStop.value
            await active.callback().value
            #expect((owner.pane?.watcherInstallation ?? owner.controller?.watcherInstallation) == nil)
            #expect((owner.pane?.task ?? owner.controller?.listingTask)?.isCancelled == true)
            #expect(owner.browser.status.stringValue == stoppedStatus)

            if let controller = owner.controller {
                // Closing a window is permanent; only a stopped, retained pane can restart.
                controller.refresh(nil)
                #expect(controller.isClosed)
                #expect(controller.watcherInstallation == nil)
                #expect(controller.listingTask?.isCancelled == true)
                #expect(controller.history == history)
                #expect(owner.browser.selected == selected)
                return
            }

            // A same-location refresh must reinstall even though history does not change.
            if let pane = owner.pane { pane.refresh() }
            else { owner.controller!.refresh(nil) }
            let restarted = try #require(owner.pane?.task ?? owner.controller?.listingTask)
            fixture.captureTasks()
            await restarted.value
            fixture.captureTasks()
            let replacement = try #require(owner.pane?.watcherInstallation ?? owner.controller?.watcherInstallation)
            #expect(replacement.location == folder.standardizedFileURL)
            #expect(replacement.generation != active.generation)
            await active.callback().value
            #expect(!restarted.isCancelled)
            #expect(owner.controller?.history == history)
            #expect(owner.address.historyMenu(in: .back).items.map(\.toolTip) == back)
            #expect(owner.address.historyMenu(in: .forward).items.map(\.toolTip) == forward)
            #expect((owner.pane?.options ?? owner.controller!.options) == options)
            #expect(owner.browser.selected == selected)
        }
    }

    @Test(arguments: [false, true])
    func stoppedOwnersRejectARealNavigationErrorBeforeRecoveryCanInstall(_ window: Bool) async throws {
        try await withAddressBarLifecycleFixture { fixture in
            let folder = try fixture.recoveryRoot()
            let missing = folder.appendingPathComponent("missing", isDirectory: true)
            let owner = AddressBarWatcherOwner(window: window, fixture: fixture)
            if let pane = owner.pane { pane.navigate(folder) }
            else { owner.controller!.navigate(folder) }
            let accepted = try #require(owner.pane?.task ?? owner.controller?.listingTask)
            fixture.captureTasks()
            await accepted.value
            fixture.captureTasks()
            let installed = try #require(owner.pane?.watcherInstallation ?? owner.controller?.watcherInstallation)
            let entries = owner.browser.entries

            if let pane = owner.pane { pane.navigate(missing) }
            else { owner.controller!.navigate(missing) }
            let failed = try #require(owner.pane?.task ?? owner.controller?.listingTask)
            fixture.captureTasks()
            // Stop synchronously before the scheduled listing can report its pre-snapshot error.
            owner.stop()
            let status = owner.browser.status.stringValue
            NSApp.delegate = nil
            await failed.value
            await installed.callback().value
            NSApp.delegate = fixture.delegate
            #expect((owner.pane?.watcherInstallation ?? owner.controller?.watcherInstallation) == nil)
            #expect((owner.pane?.task ?? owner.controller?.listingTask)?.isCancelled == true)
            #expect(owner.browser.status.stringValue == status)
            #expect(owner.browser.entries == entries)
            #expect(owner.address.current == folder)

            if let controller = owner.controller {
                controller.refresh(nil)
                #expect(controller.isClosed)
                #expect(controller.watcherInstallation == nil)
                #expect(controller.listingTask?.isCancelled == true)
                #expect(owner.browser.status.stringValue == status)
                #expect(owner.browser.entries == entries)
                return
            }

            if let pane = owner.pane { pane.refresh() }
            else { owner.controller!.refresh(nil) }
            let restarted = try #require(owner.pane?.task ?? owner.controller?.listingTask)
            fixture.captureTasks()
            await restarted.value
            fixture.captureTasks()
            let replacement = try #require(owner.pane?.watcherInstallation ?? owner.controller?.watcherInstallation)
            #expect(replacement.location == folder.standardizedFileURL)
            #expect(replacement.generation != installed.generation)
            await installed.callback().value
            #expect(!restarted.isCancelled)
        }
    }
}
}
