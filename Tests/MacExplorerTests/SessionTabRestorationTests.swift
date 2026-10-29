import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

private enum SessionWaitError: Error { case deadline }

@MainActor
private final class SessionCompletion {
    private var completed = false
    private var pending: (CheckedContinuation<Void, Error>, DispatchWorkItem)?

    func signal() {
        completed = true
        guard let (continuation, deadline) = pending else { return }
        pending = nil
        deadline.cancel()
        continuation.resume()
    }

    func wait() async throws {
        try Task.checkCancellation()
        if completed { return }
        try await withCheckedThrowingContinuation { continuation in
            let deadline = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let (continuation, _) = self.pending else { return }
                    self.pending = nil
                    continuation.resume(throwing: SessionWaitError.deadline)
                }
            }
            pending = (continuation, deadline)
            // Only failure is timed; AppKit notifications and listing callbacks complete successful waits.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: deadline)
        }
    }
}

@MainActor
private final class SessionTabFixture {
    let application = ExplorerApp()
    let root: URL
    private let previousDelegate: (any NSApplicationDelegate)?
    private var previousPreferences: [String: Any] = [:]
    private let preferences: [String: Any] = [
        "favorites": [String](), "recent": [String](), "recentFolders": [String](),
        "home.widgets.hidden": ["Quick Access", "Cloud Drives", "Locations", "Recent Folders", "Devices and Drives", "Recent Files"],
        "home.widgets.order": [String](), "sidebar.sections.hidden": [String](), "sidebar.sections.order": [String](),
        "newTabPlacement": "afterCurrent", "switchToNewTab": false, "alwaysOpenDualPane": true,
        "rememberFolderLayout": false, "adaptiveLayout": false, "adaptiveFolderLayouts": false,
        "defaultViewMode": "details", "defaultIconGrouping": "none", "showPreviewPane": false,
        "showDetailsPane": false, "compactRows": false, "fileCommandOrder": [String](),
        "hiddenFileCommandIDs": [String](), "hiddenFileCommands": [String](),
        "tagNames": [String](), "tagColors": [String: Int](), "tabs": Data()
    ]

    init() throws {
        let nativeApplication = NSApplication.shared
        root = try AppKitWindowTests.temporaryRoot("SessionTabRestoration-\(UUID().uuidString)")
        previousDelegate = nativeApplication.delegate
        for (key, value) in preferences {
            previousPreferences[key] = UserDefaults.standard.object(forKey: key)
            UserDefaults.standard.set(value, forKey: key)
        }
        nativeApplication.delegate = application
    }

    func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        try Data(name.utf8).write(to: url.appendingPathComponent("marker.txt"))
        return url
    }

    func closeSession() {
        let controllers = application.controllers
        application.controllers.removeAll()
        for controller in controllers {
            controller.showHome()
            controller.companion?.stop()
            controller.companion?.address.current = nil
            controller.headerTabs.stopTracking()
            controller.window?.delegate = nil
            controller.close()
        }
    }

    func cleanup() {
        closeSession()
        NSApplication.shared.delegate = previousDelegate
        for key in preferences.keys { UserDefaults.standard.set(previousPreferences[key], forKey: key) }
        do { try FileManager.default.removeItem(at: root) }
        catch { Issue.record(error) }
    }

    func finishListings(_ tabs: [SavedTab]) async throws {
        var completions: [SessionCompletion] = []
        for (tab, controller) in zip(tabs, application.controllers) {
            if let path = tab.path {
                let completion = SessionCompletion()
                let previous = controller.browser.selectionChanged
                controller.browser.selectionChanged = { [weak controller] entries in
                    previous?(entries)
                    if controller?.history.current?.path == path { completion.signal() }
                }
                if controller.history.current?.path == path { completion.signal() }
                completions.append(completion)
            }
            if let path = tab.companionPath, let pane = controller.companion {
                let completion = SessionCompletion()
                let previous = pane.selectionChanged
                pane.selectionChanged = { [weak pane] entries in
                    previous?(entries)
                    if pane?.location?.path == path { completion.signal() }
                }
                if pane.location?.path == path { completion.signal() }
                completions.append(completion)
            }
        }
        for completion in completions { try await completion.wait() }
    }
}

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct SessionTabRestorationTests {
    @Test func legacyJSONAndOptionalSelectionMetadataRoundTrip() throws {
        let legacy = SavedTab(path: "/fixture", options: BrowseOptions(), icons: true)
        let legacyData = try JSONEncoder().encode([legacy])
        let object = try #require(JSONSerialization.jsonObject(with: legacyData) as? [[String: Any]])
        #expect(object[0]["isSelected"] == nil)
        #expect(object[0]["isActive"] == nil)
        #expect(object[0]["isMiniaturized"] == nil)
        let decoded = try #require(JSONDecoder().decode([SavedTab].self, from: legacyData).first)
        #expect(decoded.isSelected == nil)
        #expect(decoded.isActive == nil)
        #expect(decoded.isMiniaturized == nil)
        var selected = decoded
        selected.isSelected = true
        selected.isActive = true
        selected.isMiniaturized = true
        let roundTrip = try #require(JSONDecoder().decode([SavedTab].self, from: JSONEncoder().encode([selected])).first)
        #expect(roundTrip.isSelected == true)
        #expect(roundTrip.isActive == true)
        #expect(roundTrip.isMiniaturized == true)
        #expect(roundTrip.path == legacy.path)
        #expect(roundTrip.options == legacy.options)
    }

    @Test func selectedFirstTabIsRestoredBeforeAnyListingCompletes() async throws {
        let fixture = try SessionTabFixture(); defer { fixture.cleanup() }
        let group = UUID()
        let first = try fixture.folder("first"), last = try fixture.folder("last")
        let tabs = [SavedTab(path: first.path, options: BrowseOptions(), icons: false, group: group, isSelected: true, isActive: true),
                    SavedTab(path: last.path, options: BrowseOptions(), icons: false, group: group, isSelected: false)]
        let application = fixture.application
        application.restoreSession(tabs)
        let controllers = application.controllers
        #expect(controllers.map { $0.saved.path } == tabs.map(\.path))
        #expect(controllers.allSatisfy { $0.history.current == nil })
        #expect(application.selectedTabs[group] == controllers[0].id)
        #expect(application.activeTabID == controllers[0].id)
        #expect(controllers[1].window?.isVisible == false)
        #expect(controllers.allSatisfy { $0.companion == nil })
        try await fixture.finishListings(tabs)
        #expect(application.selectedTabs[group] == controllers[0].id)
        #expect(application.activeTabID == controllers[0].id)
        #expect(controllers[1].window?.isVisible == false)
    }

    @Test func interleavedGroupsKeepSelectionOrderFramesAndIndependentPanesThroughJSON() async throws {
        let fixture = try SessionTabFixture(); defer { fixture.cleanup() }
        let a = UUID(), b = UUID()
        let primary = try fixture.folder("primary"), companion = try fixture.folder("companion")
        var primaryOptions = BrowseOptions()
        primaryOptions.showHidden = true
        primaryOptions.sort = .size
        primaryOptions.ascending = false
        var companionOptions = BrowseOptions()
        companionOptions.sort = .modified
        companionOptions.query = "marker"
        companionOptions.tag = "Blue"
        let tabs = [
            SavedTab(path: primary.path, options: primaryOptions, icons: true, group: a, companionPath: companion.path,
                     viewMode: "tiles", iconGrouping: "size", iconSize: 96, companionViewMode: "list", companionOptions: companionOptions,
                     companionIconSize: 64, companionIconGrouping: "name", groupDirection: "descending", companionGroupDirection: "ascending",
                     paneVertical: false, windowFrame: "{{100, 100}, {1000, 640}}", isSelected: true, isActive: true),
            SavedTab(path: nil, options: BrowseOptions(), icons: false, group: b, isSelected: true),
            SavedTab(path: nil, options: BrowseOptions(), icons: false, group: a, isSelected: false),
            SavedTab(path: nil, options: BrowseOptions(), icons: false, group: b, isSelected: false)
        ]
        let application = fixture.application
        application.restoreSession(tabs)
        #expect(application.controllers.map(\.group) == [a, b, a, b])
        #expect(application.selectedTabs[a] == application.controllers[0].id)
        #expect(application.selectedTabs[b] == application.controllers[1].id)
        #expect(application.activeTabID == application.controllers[0].id)
        try await fixture.finishListings(tabs)
        let saved = application.sessionTabs(keyWindow: nil, mainWindow: nil)
        #expect(saved.map(\.isSelected) == [true, true, false, false])
        #expect(saved.map(\.isActive) == [true, false, false, false])
        #expect(saved[0].windowFrame == saved[2].windowFrame)
        #expect(saved[1].windowFrame == saved[3].windowFrame)
        let decoded = try JSONDecoder().decode([SavedTab].self, from: JSONEncoder().encode(saved))
        fixture.closeSession()
        application.restoreSession(decoded)
        #expect(application.controllers.map(\.group) == [a, b, a, b])
        #expect(application.activeTabID == application.controllers[0].id)
        try await fixture.finishListings(decoded)
        let restored = application.sessionTabs(keyWindow: nil, mainWindow: nil)
        #expect(restored.map(\.path) == saved.map(\.path))
        #expect(restored.map(\.isSelected) == saved.map(\.isSelected))
        #expect(restored.map(\.isActive) == saved.map(\.isActive))
        for (actual, expected) in zip(restored, saved) {
            #expect(actual.options == expected.options)
            #expect(actual.viewMode == expected.viewMode)
            #expect(actual.iconGrouping == expected.iconGrouping)
            #expect(actual.groupDirection == expected.groupDirection)
            #expect(actual.iconSize == expected.iconSize)
            #expect(actual.companionPath == expected.companionPath)
            #expect(actual.companionOptions == expected.companionOptions)
            #expect(actual.companionViewMode == expected.companionViewMode)
            #expect(actual.companionIconGrouping == expected.companionIconGrouping)
            #expect(actual.companionGroupDirection == expected.companionGroupDirection)
            #expect(actual.companionIconSize == expected.companionIconSize)
            #expect(actual.paneVertical == expected.paneVertical)
            #expect(actual.windowFrame == expected.windowFrame)
        }
        #expect(restored[0].options == primaryOptions)
        #expect(restored[0].companionOptions == companionOptions)
    }

    @Test(arguments: [false, true])
    func missingOrFalseFlagsUseLastTabPerGroupWithoutChangingOrder(_ falseFlags: Bool) throws {
        let fixture = try SessionTabFixture(); defer { fixture.cleanup() }
        let a = UUID(), b = UUID()
        let tabs = [a, b, a, b].map { group in
            SavedTab(path: nil, options: BrowseOptions(), icons: false, group: group,
                     isSelected: falseFlags ? false : nil, isActive: falseFlags ? false : nil)
        }
        let application = fixture.application
        application.restoreSession(tabs)
        #expect(application.controllers.map(\.group) == [a, b, a, b])
        #expect(application.selectedTabs[a] == application.controllers[2].id)
        #expect(application.selectedTabs[b] == application.controllers[3].id)
        #expect(application.activeTabID == application.controllers[3].id)
        #expect(application.controllers[0].window?.isVisible == false)
        #expect(application.controllers[1].window?.isVisible == false)
    }

    @Test func backgroundNewTabKeepsRestoredSelectionAndPlacementPreference() throws {
        let fixture = try SessionTabFixture(); defer { fixture.cleanup() }
        UserDefaults.standard.set(false, forKey: "alwaysOpenDualPane")
        let group = UUID()
        let application = fixture.application
        application.restoreSession([SavedTab(path: nil, options: BrowseOptions(), icons: false, group: group, isSelected: true, isActive: true),
                                    SavedTab(path: nil, options: BrowseOptions(), icons: false, group: group)])
        let original = application.controllers.map(\.id)
        application.newTab(nil)
        #expect(application.controllers.count == 3)
        #expect(application.controllers[0].id == original[0])
        #expect(application.controllers[2].id == original[1])
        #expect(application.controllers[1].window?.isVisible == false)
        #expect(application.selectedTabs[group] == original[0])
        #expect(application.activeTabID == original[0])
        #expect(application.sessionTabs(keyWindow: nil, mainWindow: nil).map(\.isSelected) == [true, false, false])
        application.controllers[0].window?.orderOut(nil)
        #expect(application.sessionTabs(keyWindow: nil, mainWindow: nil).map(\.isSelected) == [true, false, false])
    }

    @Test func conflictingSelectionsFallBackToLastTabAndIgnoreUnselectedActiveMarkers() throws {
        let fixture = try SessionTabFixture(); defer { fixture.cleanup() }
        let a = UUID(), b = UUID()
        let tabs = [SavedTab(path: nil, options: BrowseOptions(), icons: false, group: a, isSelected: true),
                    SavedTab(path: nil, options: BrowseOptions(), icons: false, group: a, isSelected: true, isActive: true),
                    SavedTab(path: nil, options: BrowseOptions(), icons: false, group: a, isSelected: false),
                    SavedTab(path: nil, options: BrowseOptions(), icons: false, group: b, isSelected: true, isActive: true),
                    SavedTab(path: nil, options: BrowseOptions(), icons: false, group: b, isSelected: false, isActive: true)]
        let application = fixture.application
        application.restoreSession(tabs)
        #expect(application.selectedTabs[a] == application.controllers[2].id)
        #expect(application.selectedTabs[b] == application.controllers[3].id)
        #expect(application.activeTabID == application.controllers[3].id)
        let saved = application.sessionTabs(keyWindow: nil, mainWindow: nil)
        #expect(saved.map(\.isSelected) == [false, false, true, true, false])
        #expect(saved.map(\.isActive) == [false, false, false, true, false])
    }

    @Test func conflictingActiveMarkersFallBackToTheLastGroup() throws {
        let fixture = try SessionTabFixture(); defer { fixture.cleanup() }
        let groups = [UUID(), UUID(), UUID()]
        let tabs = groups.enumerated().map { index, group in
            SavedTab(path: nil, options: BrowseOptions(), icons: false, group: group,
                     isSelected: true, isActive: index < 2)
        }
        let application = fixture.application
        application.restoreSession(tabs)
        #expect(application.activeTabID == application.controllers[2].id)
        #expect(application.sessionTabs(keyWindow: nil, mainWindow: nil).map(\.isActive) == [false, false, true])
    }

    @Test func legacyTabsWithoutGroupIDsRemainOneOrderedGroup() throws {
        let fixture = try SessionTabFixture(); defer { fixture.cleanup() }
        let tabs = (0..<3).map { _ in SavedTab(path: nil, options: BrowseOptions(), icons: false) }
        let application = fixture.application
        application.restoreSession(tabs)
        #expect(Set(application.controllers.map(\.group)).count == 1)
        #expect(application.activeTabID == application.controllers[2].id)
        #expect(application.sessionTabs(keyWindow: nil, mainWindow: nil).map(\.isSelected) == [false, false, true])
    }

    @Test func backgroundMainWindowAndOwnedKeyWindowTakePrecedenceInSavedSession() throws {
        let fixture = try SessionTabFixture(); defer { fixture.cleanup() }
        let a = UUID(), b = UUID()
        let application = fixture.application
        application.restoreSession([SavedTab(path: nil, options: BrowseOptions(), icons: false, group: a, isSelected: true, isActive: true),
                                    SavedTab(path: nil, options: BrowseOptions(), icons: false, group: b, isSelected: true)])
        let first = application.controllers[0].window!, second = application.controllers[1].window!
        let background = application.sessionTabs(keyWindow: nil, mainWindow: second)
        #expect(background.map(\.isActive) == [false, true])
        let panel = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        #expect(application.sessionTabs(keyWindow: panel, mainWindow: second).map(\.isActive) == [false, true])
        #expect(application.sessionTabs(keyWindow: first, mainWindow: second).map(\.isActive) == [true, false])
    }

    @Test func minimizedSelectedTabStaysLogicalSelectionAndRoundTripsWhileHiddenSiblingsStayHidden() async throws {
        let fixture = try SessionTabFixture(); defer { fixture.cleanup() }
        let completion = SessionCompletion()
        let observer = NotificationCenter.default.addObserver(forName: NSWindow.didMiniaturizeNotification, object: nil, queue: .main) { notification in
            let window = notification.object as? NSWindow
            MainActor.assumeIsolated {
                if window === fixture.application.controllers.first?.window {
                    completion.signal()
                }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let a = UUID(), b = UUID()
        let application = fixture.application
        let tabs = [SavedTab(path: nil, options: BrowseOptions(), icons: false, group: a, isSelected: true, isActive: true, isMiniaturized: true),
                    SavedTab(path: nil, options: BrowseOptions(), icons: false, group: b, isSelected: true),
                    SavedTab(path: nil, options: BrowseOptions(), icons: false, group: a, isSelected: false, isMiniaturized: true)]
        application.restoreSession(tabs)
        #expect(application.activeTabID == application.controllers[0].id)
        try await completion.wait()
        #expect(application.selectedTabs[a] == application.controllers[0].id)
        #expect(application.controllers[0].window?.isMiniaturized == true)
        #expect(application.controllers[2].window?.isVisible == false)
        #expect(application.controllers[2].window?.isMiniaturized == false)
        let saved = application.sessionTabs(keyWindow: nil, mainWindow: nil)
        #expect(saved.map(\.isSelected) == [true, true, false])
        #expect(saved.map(\.isActive) == [true, false, false])
        #expect(saved.map(\.isMiniaturized) == [true, false, nil])
        let decoded = try JSONDecoder().decode([SavedTab].self, from: JSONEncoder().encode(saved))
        #expect(decoded[0].isMiniaturized == true)
        #expect(decoded[0].isSelected == true)
        #expect(decoded[0].isActive == true)
        fixture.closeSession()
        let restoredCompletion = SessionCompletion()
        let restoredObserver = NotificationCenter.default.addObserver(forName: NSWindow.didMiniaturizeNotification, object: nil, queue: .main) { notification in
            let window = notification.object as? NSWindow
            MainActor.assumeIsolated {
                if window === fixture.application.controllers.first?.window {
                    restoredCompletion.signal()
                }
            }
        }
        defer { NotificationCenter.default.removeObserver(restoredObserver) }
        application.restoreSession(decoded)
        try await restoredCompletion.wait()
        #expect(application.selectedTabs[a] == application.controllers[0].id)
        #expect(application.activeTabID == application.controllers[0].id)
        #expect(application.controllers[0].window?.isMiniaturized == true)
        #expect(application.controllers[2].window?.isVisible == false)
    }
}
}
