import AppKit
import Testing
@testable import ExplorerCore
@testable import MacExplorer

@MainActor
private final class NativeCloseModal {
    private let count: Int
    private let response: String
    private let existingWindows: Set<ObjectIdentifier>
    private var armed = true
    private(set) var clicked = false
    private(set) var timedOut = false
    private var ready: Timer?
    private var watchdog: Timer?

    init(count: Int, response: String) {
        self.count = count
        self.response = response
        existingWindows = Set(NSApp.windows.map(ObjectIdentifier.init))
    }

    private func views(_ view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap(views)
    }

    private var operationModal: NSWindow? {
        guard armed, let window = NSApp.modalWindow,
              !existingWindows.contains(ObjectIdentifier(window)) else { return nil }
        return window
    }

    private var ownedModal: NSWindow? {
        guard let window = operationModal, let content = window.contentView else { return nil }
        let labels = views(content).compactMap { ($0 as? NSTextField)?.stringValue }
        guard labels.contains("Close \(count) tabs?"),
              labels.contains("You can reopen recently closed tabs from the Window menu.") else { return nil }
        return window
    }

    func invoke(_ operation: () -> Void) {
        // Timers run inside synchronous NSAlert.runModal, without a second MainActor task.
        let ready = Timer(fire: .distantPast, interval: 0, repeats: false) { [self] _ in
            MainActor.assumeIsolated {
                guard let window = ownedModal, let content = window.contentView else { return }
                let buttons = views(content).compactMap { $0 as? NSButton }
                guard buttons.filter({ $0.title == "Close Tabs" }).count == 1,
                      buttons.filter({ $0.title == "Cancel" }).count == 1,
                      let button = buttons.first(where: { $0.title == response }) else { return }
                window.animationBehavior = .none
                clicked = true
                button.performClick(nil)
            }
        }
        let watchdog = Timer(fire: Date(timeIntervalSinceNow: 5), interval: 0, repeats: false) { [self] _ in
            MainActor.assumeIsolated {
                // A changed label must not disable cleanup of this operation's new modal.
                guard operationModal != nil else { return }
                timedOut = true
                Issue.record("Owned close confirmation did not complete before its deadline.")
                NSApp.abortModal()
            }
        }
        self.ready = ready
        self.watchdog = watchdog
        RunLoop.main.add(ready, forMode: .modalPanel)
        RunLoop.main.add(watchdog, forMode: .modalPanel)
        defer {
            armed = false
            ready.invalidate()
            watchdog.invalidate()
            self.ready = nil
            self.watchdog = nil
        }
        operation()
        #expect(NSApp.modalWindow == nil)
    }
}

@MainActor
private final class NativeCloseFixture {
    let details: DetailsWidthFixture
    var application: ExplorerApp { details.application }
    private let previousConfirmation: Any?
    private var tasks: [Task<Void, Never>] = []
    private var queries: [Task<TagMetadataQuery.Result, any Error>] = []

    init() throws {
        previousConfirmation = UserDefaults.standard.object(forKey: "confirmClosingMultipleTabs")
        let policy = TagMetadataReadPolicy(
            location: { _ in throw TagMutationFailure.unavailableMetadata },
            physicalURL: { _ in throw TagMutationFailure.unavailableMetadata },
            tagNames: { _ in throw TagMutationFailure.unavailableMetadata })
        let io = TagMutationIO(
            open: { _ in throw TagMutationFailure.unavailableMetadata },
            close: { _ in Issue.record("Unexpected tag descriptor in Home-only close fixture.") },
            status: { _ in throw TagMutationFailure.unavailableMetadata },
            pathStatus: { _ in throw TagMutationFailure.unavailableMetadata },
            read: { _ in throw TagMutationFailure.unavailableMetadata },
            write: { _, _, _ in throw TagMutationFailure.unavailableMetadata })
        details = try DetailsWidthFixture(tagEngine: TagMutationEngine(policy: policy, io: io, recognizedRoots: []))
        UserDefaults.standard.removeObject(forKey: "confirmClosingMultipleTabs")
        application.windowFactory = { [unowned self] saved in
            // DetailsWidthFixture owns cleanup; ExplorerApp owns insertion during restore/reopen.
            let controller = details.window(saved: saved,
                commitFactory: { GitCommitDetails(reader: { _, _, _ in nil }, debounce: {}) },
                readDirectory: { _, _, _ in
                    Issue.record("Home-only close fixture requested a directory listing.")
                    throw CancellationError()
                }, gitReader: { _ in nil })
            controller.window?.animationBehavior = .none
            application.controllers.removeAll { $0 === controller }
            return controller
        }
    }

    func restore(_ groups: [UUID]) -> [ExplorerWindow] {
        application.restoreSession(groups.enumerated().map { index, group in
            SavedTab(path: nil, options: BrowseOptions(), icons: false, group: group, iconSize: Double(48 + index * 8))
        })
        return application.controllers
    }

    func menuItem(_ title: String, owner: ExplorerWindow) throws -> NSMenuItem {
        application.selectWindow(try #require(owner.window))
        let menu = NSMenu()
        owner.headerTabs.menuNeedsUpdate(menu)
        let item = try #require(menu.item(withTitle: title))
        #expect(item.target === owner.headerTabs)
        #expect(item.representedObject as? ExplorerWindow === owner)
        return item
    }

    func captureWork() {
        for controller in application.controllers {
            // Home never starts the address bar's non-injectable constructor-time folder reader.
            #expect(controller.history.location == .home)
            #expect(controller.companion == nil)
            #expect(controller.address.folderTasks.isEmpty)
            tasks += [controller.listingTask, controller.gitTask, controller.browser.detailsFitTask,
                      controller.browser.automaticDetailsFitTask, controller.scopedTagSearch.deliveryTask].compactMap { $0 }
            tasks += Array(controller.address.folderTasks.values)
            if let query = controller.scopedTagSearch.queryTask { queries.append(query) }
        }
    }

    func cleanup() async {
        captureWork()
        for task in tasks { task.cancel() }
        for query in queries { query.cancel() }
        for task in tasks { await task.value }
        for query in queries { _ = await query.result }
        await details.cleanup()
        UserDefaults.standard.set(previousConfirmation, forKey: "confirmClosingMultipleTabs")
    }
}

@MainActor
private func withNativeCloseFixture(_ body: @MainActor (NativeCloseFixture) throws -> Void) async throws {
    try #require(NSApplication.shared.modalWindow == nil)
    let fixture = try NativeCloseFixture()
    do { try body(fixture) }
    catch {
        await fixture.cleanup()
        throw error
    }
    await fixture.cleanup()
}

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct NativeTabCloseConfirmationTests {
    @Test(arguments: [0, 1])
    func zeroOrOneRequestedTabDoesNotPrompt(_ count: Int) async throws {
        try await withNativeCloseFixture { fixture in
            let group = UUID(), unrelated = UUID()
            let controllers = fixture.restore(Array(repeating: group, count: count + 1) + [unrelated])
            let owner = controllers[0]
            let item = try fixture.menuItem("Close Tabs to the Right", owner: owner)
            let modal = NativeCloseModal(count: count, response: "Cancel")
            fixture.captureWork()
            let action = try #require(item.action)
            modal.invoke {
                #expect(NSApp.sendAction(action, to: item.target, from: item))
            }
            #expect(!modal.clicked)
            #expect(!modal.timedOut)
            #expect(fixture.application.controllers.map(\.id) == [owner.id, controllers.last!.id])
            #expect(controllers.dropFirst().dropLast().allSatisfy { $0.isClosed })
            #expect(!controllers.last!.isClosed)
            #expect(fixture.application.selectedTabs[group] == owner.id)
            #expect(fixture.application.activeTabID == owner.id)
        }
    }

    @Test func explicitlyDisabledConfirmationClosesMultipleTabsWithoutPrompt() async throws {
        try await withNativeCloseFixture { fixture in
            UserDefaults.standard.set(false, forKey: "confirmClosingMultipleTabs")
            let group = UUID(), unrelated = UUID()
            let controllers = fixture.restore([group, unrelated, group, group])
            let owner = controllers[0]
            let item = try fixture.menuItem("Close Other Tabs", owner: owner)
            let modal = NativeCloseModal(count: 2, response: "Cancel")
            fixture.captureWork()
            let action = try #require(item.action)
            modal.invoke {
                #expect(NSApp.sendAction(action, to: item.target, from: item))
            }
            #expect(!modal.clicked)
            #expect(!modal.timedOut)
            #expect(fixture.application.controllers.map(\.id) == [owner.id, controllers[1].id])
            #expect(controllers[2].isClosed && controllers[3].isClosed)
            #expect(!controllers[1].isClosed)
        }
    }

    @Test(arguments: ["Close Tabs to the Left", "Close Other Tabs", "Close Tabs to the Right"])
    func cancelPreservesSessionAndExistingClosedHistory(_ title: String) async throws {
        try await withNativeCloseFixture { fixture in
            let group = UUID(), unrelated = UUID(), historyGroup = UUID()
            let controllers = fixture.restore([group, unrelated, group, group, unrelated, group, group, historyGroup])
            let application = fixture.application
            let seed = controllers[7]
            let seedSize = seed.saved.iconSize
            fixture.captureWork()
            seed.window!.performClose(nil)
            let owner = controllers[3]
            let item = try fixture.menuItem(title, owner: owner)
            application.selectWindow(controllers[1].window!)
            let ids = application.controllers.map(\.id)
            let groups = application.controllers.map(\.group)
            let selected = application.selectedTabs
            let active = application.activeTabID
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let session = try encoder.encode(application.sessionTabs(keyWindow: nil, mainWindow: nil))
            let windows = application.controllers.map { $0.window! }
            let visible = windows.map(\.isVisible)
            let count = title == "Close Other Tabs" ? 4 : 2
            let modal = NativeCloseModal(count: count, response: "Cancel")
            fixture.captureWork()
            let action = try #require(item.action)
            modal.invoke {
                #expect(NSApp.sendAction(action, to: item.target, from: item))
            }
            #expect(modal.clicked)
            #expect(!modal.timedOut)
            #expect(application.controllers.map(\.id) == ids)
            #expect(application.controllers.map(\.group) == groups)
            #expect(application.controllers.allSatisfy { !$0.isClosed })
            #expect(application.controllers.map { $0.window! } == windows)
            #expect(windows.map(\.isVisible) == visible)
            #expect(application.selectedTabs == selected)
            #expect(application.activeTabID == active)
            #expect(try encoder.encode(application.sessionTabs(keyWindow: nil, mainWindow: nil)) == session)
            application.reopenTab(nil)
            #expect(application.controllers.count == ids.count + 1)
            #expect(application.controllers.last?.group == historyGroup)
            #expect(application.controllers.last?.saved.iconSize == seedSize)
            let reopened = application.controllers.map(\.id)
            application.reopenTab(nil)
            #expect(application.controllers.map(\.id) == reopened)
        }
    }

    @Test(arguments: ["Close Tabs to the Left", "Close Other Tabs", "Close Tabs to the Right"])
    func confirmClosesRequestedOwnerGroupAndCanReopen(_ title: String) async throws {
        try await withNativeCloseFixture { fixture in
            // The other cases exercise the absent preference's default; this covers explicit true.
            if title == "Close Other Tabs" { UserDefaults.standard.set(true, forKey: "confirmClosingMultipleTabs") }
            let group = UUID(), unrelated = UUID()
            let controllers = fixture.restore([group, unrelated, group, group, unrelated, group, group])
            let application = fixture.application
            let owner = controllers[3]
            let item = try fixture.menuItem(title, owner: owner)
            application.selectWindow(controllers[1].window!)
            #expect(application.activeTabID == controllers[1].id)
            let unrelatedSelection = application.selectedTabs[unrelated]
            let unrelatedWindows = [controllers[1].window!, controllers[4].window!]
            let unrelatedVisibility = unrelatedWindows.map(\.isVisible)
            let closing = title == "Close Tabs to the Left" ? [controllers[0], controllers[2]]
                : title == "Close Tabs to the Right" ? [controllers[5], controllers[6]]
                : [controllers[0], controllers[2], controllers[5], controllers[6]]
            let closingIDs = Set(closing.map(\.id))
            let expected = controllers.filter { !closingIDs.contains($0.id) }
            let lastClosed = closing.last!.saved
            let modal = NativeCloseModal(count: closing.count, response: "Close Tabs")
            fixture.captureWork()
            let action = try #require(item.action)
            modal.invoke {
                #expect(NSApp.sendAction(action, to: item.target, from: item))
            }
            #expect(modal.clicked)
            #expect(!modal.timedOut)
            #expect(application.controllers.map(\.id) == expected.map(\.id))
            #expect(application.controllers.map(\.group) == expected.map(\.group))
            #expect(closing.allSatisfy { $0.isClosed })
            #expect(closing.allSatisfy { $0.window?.isVisible == false })
            #expect(expected.allSatisfy { !$0.isClosed })
            #expect(application.controllers.filter { $0.group == unrelated }.map(\.id) == [controllers[1].id, controllers[4].id])
            #expect(application.selectedTabs[unrelated] == unrelatedSelection)
            #expect([controllers[1].window!, controllers[4].window!] == unrelatedWindows)
            #expect(unrelatedWindows.map(\.isVisible) == unrelatedVisibility)
            #expect(application.selectedTabs[group] == owner.id)
            #expect(application.activeTabID == owner.id)
            let session = application.sessionTabs(keyWindow: nil, mainWindow: nil)
            #expect(session.filter { $0.group == group && $0.isSelected == true }.count == 1)
            #expect(session.first { $0.isActive == true }?.iconSize == owner.saved.iconSize)
            application.reopenTab(nil)
            let reopened = try #require(application.controllers.last)
            #expect(application.controllers.count == expected.count + 1)
            #expect(reopened.group == group)
            #expect(reopened.saved.iconSize == lastClosed.iconSize)
            #expect(!closingIDs.contains(reopened.id))
            #expect(application.selectedTabs[group] == reopened.id)
            #expect(application.activeTabID == reopened.id)
        }
    }
}
}
