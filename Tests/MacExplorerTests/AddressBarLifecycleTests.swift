import AppKit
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
    var controllers: [ExplorerWindow] = []
    var panes: [CompanionPane] = []

    init() throws {
        let application = NSApplication.shared
        let suite = "AddressBarLifecycle-\(UUID().uuidString)"
        self.suite = suite
        previousDelegate = application.delegate
        preferences = ["tabs", "favorites", "recentFolders"].map { ($0, UserDefaults.standard.object(forKey: $0)) }
        defaults = try #require(UserDefaults(suiteName: suite))
        delegate = ExplorerApp()
        UserDefaults.standard.set([String](), forKey: "favorites")
        UserDefaults.standard.set([String](), forKey: "recentFolders")
        application.delegate = delegate
    }

    func attach(_ address: AddressBar) {
        address.readFolders = { [reader] folder, showHidden in
            try await reader.read(folder, showHidden: showHidden)
        }
        addresses.append(address)
    }

    @discardableResult
    func captureTasks() -> [Task<Void, Never>] {
        let pending = addresses.flatMap { Array($0.folderTasks.values) }
        tasks.append(contentsOf: pending)
        return pending
    }

    func cleanup() async {
        NSApp.delegate = delegate
        captureTasks()
        for address in addresses { address.cancelPendingWork() }
        for pane in panes { pane.stop() }
        for controller in controllers {
            controller.companion?.stop()
            controller.headerTabs.stopTracking()
            controller.window?.delegate = nil
            controller.close()
        }
        reader.finish()
        for task in tasks { await task.value }
        NSApp.delegate = previousDelegate
        for (key, value) in preferences { UserDefaults.standard.set(value, forKey: key) }
        defaults.removePersistentDomain(forName: suite)
        withExtendedLifetime(delegate) {}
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
            let controller = ExplorerWindow(layoutDefaults: fixture.defaults)
            fixture.controllers.append(controller)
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

            controller.close()
            #expect(tasks.allSatisfy { $0.isCancelled })
            #expect(controller.address.folderTasks.isEmpty)
            #expect(pane.address.folderTasks.isEmpty)
            #expect(controller.address.current == primary)
            #expect(pane.address.current == secondary)
            NSApp.delegate = nil
            fixture.reader.complete(fixture.reader.requests, failing: failing)
            for task in tasks { await task.value }
            #expect(primaryMenu.items.map { ObjectIdentifier($0) } == primaryItems)
            #expect(secondaryMenu.items.map { ObjectIdentifier($0) } == secondaryItems)
        }
    }
}
}
