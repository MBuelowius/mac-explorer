import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

private enum HomeMenuWaitError: Error {
    case deadline
}

@MainActor
private final class HomeMenuCompletion {
    private(set) var count = 0
    private var pending: (CheckedContinuation<Void, Error>, DispatchWorkItem)?

    func signal() {
        count += 1
        guard let (continuation, deadline) = pending else { return }
        pending = nil
        deadline.cancel()
        continuation.resume()
    }

    func wait() async throws {
        try Task.checkCancellation()
        if count > 0 { return }
        try await withCheckedThrowingContinuation { continuation in
            precondition(pending == nil)
            // Time bounds failure only; navigation callbacks resume successful waits.
            let deadline = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let (continuation, _) = self.pending else { return }
                    self.pending = nil
                    continuation.resume(throwing: HomeMenuWaitError.deadline)
                }
            }
            pending = (continuation, deadline)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: deadline)
        }
    }
}

@MainActor
private final class HomeMenuFixture {
    let root: URL
    let application = ExplorerApp()
    private let previousDelegate: (any NSApplicationDelegate)?
    private var previousPreferences: [String: Any] = [:]
    private let preferences: [String: Any] = [
        "favorites": [String](), "recent": [String](), "recentFolders": [String](),
        "home.widgets.hidden": ["Cloud Drives", "Locations", "Devices and Drives", "Recent Files"],
        "home.widgets.order": [String](), "newTabPlacement": "afterCurrent", "switchToNewTab": false,
        "sidebar.sections.hidden": [String](), "sidebar.sections.order": [String](),
        "alwaysOpenDualPane": false, "openFoldersInTabs": true, "rememberFolderLayout": false, "adaptiveLayout": false,
        "defaultViewMode": "details", "defaultIconGrouping": "none", "showPreviewPane": false,
        "showDetailsPane": false, "fileCommandOrder": [String](), "hiddenFileCommandIDs": [String](),
        "hiddenFileCommands": [String](), "tagNames": [String](), "tagColors": [String: Int](),
        "tabs": Data()
    ]

    init() throws {
        let nativeApplication = NSApplication.shared
        previousDelegate = nativeApplication.delegate
        root = try AppKitWindowTests.temporaryRoot("HomeLocationMenu-\(UUID().uuidString)")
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

    func window() -> ExplorerWindow {
        let controller = ExplorerWindow()
        controller.window?.animationBehavior = .none
        application.controllers.append(controller)
        return controller
    }

    func cleanup() throws {
        let controllers = application.controllers
        for controller in controllers { controller.window?.orderOut(nil) }
        for controller in controllers {
            // Invalidate pending primary deliveries before restoring the application delegate.
            controller.showHome()
            controller.companion?.stop()
            controller.companion?.address.current = nil
            controller.close()
        }
        application.controllers.removeAll()
        NSApplication.shared.delegate = previousDelegate
        for key in preferences.keys { UserDefaults.standard.set(previousPreferences[key], forKey: key) }
        try FileManager.default.removeItem(at: root)
    }
}

@MainActor
private func homeLocationButton(_ url: URL, in home: HomeView) throws -> LocationButton {
    var pending = [home.view]
    while let view = pending.popLast() {
        if let button = view as? LocationButton, button.url?.path == url.path { return button }
        pending.append(contentsOf: view.subviews)
    }
    throw CocoaError(.fileNoSuchFile)
}

@MainActor
private func homeLocationMenu(_ url: URL, in home: HomeView) throws -> NSMenu {
    try #require(homeLocationButton(url, in: home).menu)
}

@MainActor
private func invokeHomeMenu(_ title: String, in menu: NSMenu) throws {
    menu.update()
    let index = try #require(menu.items.firstIndex { $0.title == title })
    #expect(menu.items[index].isEnabled)
    menu.performActionForItem(at: index)
}

@MainActor
private func primaryHomeCompletion(_ controller: ExplorerWindow, at url: URL) -> HomeMenuCompletion {
    let completed = HomeMenuCompletion()
    let previous = controller.browser.selectionChanged
    controller.browser.selectionChanged = { [weak controller] entries in
        previous?(entries)
        if controller?.history.current?.path == url.path, controller?.browser.showingHome == false {
            completed.signal()
        }
    }
    return completed
}

@MainActor
private func companionHomeCompletion(_ pane: CompanionPane, at url: URL) -> HomeMenuCompletion {
    let completed = HomeMenuCompletion()
    let previous = pane.changed
    pane.changed = { [weak pane] in
        previous?()
        if pane?.location?.path == url.path { completed.signal() }
    }
    return completed
}

@MainActor
private func homeHistory(_ controller: ExplorerWindow, previous: URL, next: URL) -> NavigationHistory {
    var history = NavigationHistory(initialLocation: .folder(previous))
    history.visitHome()
    history.visit(next)
    history.goBack()
    controller.showHome(proposedHistory: history)
    return history
}

extension AppKitWindowTests {
@Suite @MainActor
struct HomeLocationMenuTests {
    @Test func menusCaptureTheirLocationAcrossRebuildsAndRetainExistingActions() throws {
        let fixture = try HomeMenuFixture(); defer { try? fixture.cleanup() }
        let first = try fixture.folder("First")
        let second = try fixture.folder("Second")
        UserDefaults.standard.set([first.path], forKey: "favorites")
        UserDefaults.standard.set([first.path, second.path], forKey: "recentFolders")
        let home = HomeView()
        var destinations: [(URL, HomeLocationDestination)] = []
        var visits: [URL] = []
        home.openDestination = { destinations.append(($0, $1)) }
        home.navigate = { visits.append($0) }
        home.update(application: fixture.application)
        let button = try homeLocationButton(first, in: home)
        let menu = try #require(button.menu)
        #expect(menu.items.map(\.title) == ["Open in New Tab", "Open in New Window", "Open in Other Pane", "",
                                           "Unpin from Quick Access", "Remove from Recent Folders"])
        for title in ["Open in New Tab", "Open in New Window", "Open in Other Pane"] {
            try invokeHomeMenu(title, in: menu)
        }
        #expect(destinations.map { $0.0.path } == [first.path, first.path, first.path])
        #expect(destinations.map { $0.1 } == [.newTab, .newWindow, .otherPane])
        #expect(visits.isEmpty)
        button.performClick(nil)
        #expect(visits.map(\.path) == [first.path])
        #expect(button.accessibilityLabel() == "Open First")

        try invokeHomeMenu("Unpin from Quick Access", in: menu)
        #expect(fixture.application.favorites.isEmpty)
        try invokeHomeMenu("Pin to Quick Access", in: homeLocationMenu(first, in: home))
        #expect(fixture.application.favorites.map(\.path) == [first.path])
        try invokeHomeMenu("Remove from Recent Folders", in: homeLocationMenu(first, in: home))
        #expect(fixture.application.recentFolders.map(\.path) == [second.path])
        #expect(fixture.application.favorites.map(\.path) == [first.path])

        UserDefaults.standard.set([second.path], forKey: "favorites")
        home.update(application: fixture.application)
        try invokeHomeMenu("Open in New Tab", in: homeLocationMenu(second, in: home))
        try invokeHomeMenu("Open in Other Pane", in: menu)
        #expect(destinations.suffix(2).map { $0.0.path } == [second.path, first.path])
        #expect(visits.map(\.path) == [first.path])
    }

    @Test func standaloneHomeDoesNotAdvertiseUnwiredDestinations() throws {
        let fixture = try HomeMenuFixture(); defer { try? fixture.cleanup() }
        let folder = try fixture.folder("Folder")
        UserDefaults.standard.set([folder.path], forKey: "favorites")
        let home = HomeView()
        home.update(application: fixture.application)
        #expect(try homeLocationMenu(folder, in: home).items.map(\.title) == ["Unpin from Quick Access"])
    }

    @Test(arguments: ["afterCurrent", "end"], [false, true])
    func newTabUsesOwnerGroupPlacementAndFocusPreferences(_ placement: String, _ switchToTab: Bool) async throws {
        let fixture = try HomeMenuFixture(); defer { try? fixture.cleanup() }
        let folder = try fixture.folder("Destination")
        let other = try fixture.folder("Companion")
        UserDefaults.standard.set([folder.path], forKey: "favorites")
        UserDefaults.standard.set(placement, forKey: "newTabPlacement")
        UserDefaults.standard.set(switchToTab, forKey: "switchToNewTab")
        let source = fixture.window()
        let history = homeHistory(source, previous: other, next: folder)
        source.openCompanion(other)
        let pane = try #require(source.companion)
        try await companionHomeCompletion(pane, at: other).wait()
        source.secondaryIsActive = true
        let tail = fixture.window()
        tail.group = source.group
        let unrelated = fixture.window()
        let menu = try homeLocationMenu(folder, in: source.browser.home)
        fixture.application.selectWindow(try #require(unrelated.window))

        try invokeHomeMenu("Open in New Tab", in: menu)
        let opened = try #require(fixture.application.controllers.first {
            $0 !== source && $0 !== tail && $0 !== unrelated
        })
        #expect(opened.saved.path == folder.path)
        #expect(opened.group == source.group)
        #expect(opened.window !== source.window)
        let expected = placement == "afterCurrent" ? [source.id, opened.id, tail.id, unrelated.id]
                                                  : [source.id, tail.id, unrelated.id, opened.id]
        #expect(fixture.application.controllers.map(\.id) == expected)
        // The background test process can verify visibility; OS key focus requires native acceptance.
        #expect(opened.window?.isVisible == switchToTab)
        #expect(source.window?.isVisible == !switchToTab)
        try await primaryHomeCompletion(opened, at: folder).wait()
        #expect(opened.history.current?.path == folder.path)
        #expect(opened.browser.entries.map { $0.url.deletingLastPathComponent().path } == [folder.path])
        #expect(source.history == history)
        #expect(source.browser.showingHome)
        #expect(source.secondaryIsActive)
        #expect(source.companion === pane)
        #expect(pane.location?.path == other.path)
        #expect(!pane.canGoBack && !pane.canGoForward)
    }

    @Test func newWindowUsesTheNativeOpenerAndPreservesHomeAndCompanion() async throws {
        let fixture = try HomeMenuFixture(); defer { try? fixture.cleanup() }
        let folder = try fixture.folder("Destination")
        let other = try fixture.folder("Companion")
        UserDefaults.standard.set([folder.path], forKey: "favorites")
        let source = fixture.window()
        let history = homeHistory(source, previous: other, next: folder)
        source.openCompanion(other)
        let pane = try #require(source.companion)
        try await companionHomeCompletion(pane, at: other).wait()
        source.secondaryIsActive = true

        try invokeHomeMenu("Open in New Window", in: homeLocationMenu(folder, in: source.browser.home))
        let opened = try #require(fixture.application.controllers.first { $0 !== source })
        #expect(opened.saved.path == folder.path)
        #expect(opened.group != source.group)
        #expect(opened.window !== source.window)
        #expect(opened.window?.isVisible == true)
        #expect(source.window?.isVisible == true)
        try await primaryHomeCompletion(opened, at: folder).wait()
        #expect(opened.history.current?.path == folder.path)
        #expect(source.history == history)
        #expect(source.browser.showingHome && source.secondaryIsActive)
        #expect(source.companion === pane)
        #expect(pane.location?.path == other.path)
        #expect(!pane.canGoBack && !pane.canGoForward)
    }

    @Test func otherPaneCreatesThenReusesTheCompanionAndOrdinaryActivationStillUsesPrimary() async throws {
        let fixture = try HomeMenuFixture(); defer { try? fixture.cleanup() }
        let first = try fixture.folder("First")
        let second = try fixture.folder("Second")
        UserDefaults.standard.set([first.path, second.path], forKey: "favorites")
        let source = fixture.window()
        let history = homeHistory(source, previous: first, next: second)

        try invokeHomeMenu("Open in Other Pane", in: homeLocationMenu(first, in: source.browser.home))
        let pane = try #require(source.companion)
        try await companionHomeCompletion(pane, at: first).wait()
        #expect(source.paneSplit.splitViewItems.count == 2)
        #expect(pane.location?.path == first.path)
        #expect(source.history == history)
        #expect(source.browser.showingHome && !source.secondaryIsActive)

        source.secondaryIsActive = true
        let secondCompleted = companionHomeCompletion(pane, at: second)
        try invokeHomeMenu("Open in Other Pane", in: homeLocationMenu(second, in: source.browser.home))
        try await secondCompleted.wait()
        #expect(source.companion === pane)
        #expect(source.paneSplit.splitViewItems.count == 2)
        #expect(pane.location?.path == second.path)
        #expect(pane.browser.entries.map { $0.url.deletingLastPathComponent().path } == [second.path])
        #expect(pane.canGoBack && !pane.canGoForward)
        #expect(source.history == history)
        #expect(source.browser.showingHome && source.secondaryIsActive)

        let backCompleted = companionHomeCompletion(pane, at: first)
        pane.goBack()
        try await backCompleted.wait()
        #expect(pane.location?.path == first.path)
        #expect(!pane.canGoBack && pane.canGoForward)
        let forwardCompleted = companionHomeCompletion(pane, at: second)
        pane.goForward()
        try await forwardCompleted.wait()
        let primaryCompleted = primaryHomeCompletion(source, at: first)
        try homeLocationButton(first, in: source.browser.home).performClick(nil)
        try await primaryCompleted.wait()
        #expect(source.history.current?.path == first.path)
        #expect(!source.browser.showingHome && !source.secondaryIsActive)
        #expect(pane.location?.path == second.path)
        #expect(pane.canGoBack && !pane.canGoForward)
        #expect(fixture.application.controllers.count == 1)
    }

    @Test func failedAndSupersededOtherPaneNavigationDoNotCommitLocationsOrPrimaryHistory() async throws {
        let fixture = try HomeMenuFixture(); defer { try? fixture.cleanup() }
        let initial = try fixture.folder("Initial")
        let superseded = try fixture.folder("Superseded")
        let winner = try fixture.folder("Winner")
        let removed = try fixture.folder("Removed")
        UserDefaults.standard.set([initial.path, superseded.path, winner.path, removed.path], forKey: "favorites")
        let source = fixture.window()
        let history = homeHistory(source, previous: initial, next: winner)
        try invokeHomeMenu("Open in Other Pane", in: homeLocationMenu(initial, in: source.browser.home))
        let pane = try #require(source.companion)
        try await companionHomeCompletion(pane, at: initial).wait()
        source.secondaryIsActive = true
        let failed = HomeMenuCompletion()
        var errors: [Error] = []
        pane.reportError = { errors.append($0); failed.signal() }
        let staleMenu = try homeLocationMenu(removed, in: source.browser.home)
        try FileManager.default.removeItem(at: removed)
        try invokeHomeMenu("Open in Other Pane", in: staleMenu)
        try await failed.wait()
        #expect(errors.count == 1)
        #expect(pane.location?.path == initial.path)
        #expect(!pane.canGoBack && !pane.canGoForward)
        #expect(source.history == history)
        #expect(source.browser.showingHome && source.secondaryIsActive)

        var committed: [URL] = []
        let completed = HomeMenuCompletion()
        let previous = pane.changed
        pane.changed = { [weak pane] in
            previous?()
            if let location = pane?.location { committed.append(location); completed.signal() }
        }
        try invokeHomeMenu("Open in Other Pane", in: homeLocationMenu(superseded, in: source.browser.home))
        try invokeHomeMenu("Open in Other Pane", in: homeLocationMenu(winner, in: source.browser.home))
        try await completed.wait()
        #expect(committed.map(\.path) == [winner.path])
        #expect(pane.location?.path == winner.path)
        #expect(errors.count == 1)
        let backCompleted = companionHomeCompletion(pane, at: initial)
        pane.goBack()
        try await backCompleted.wait()
        #expect(pane.location?.path == initial.path)
        #expect(!pane.canGoBack && pane.canGoForward)
        #expect(source.history == history)
        #expect(source.browser.showingHome && source.secondaryIsActive)
        #expect(source.paneSplit.splitViewItems.count == 2)
    }
}
}

private enum NavigationTabInput: CaseIterable, Sendable {
    case command, middle

    @MainActor func click(_ view: NSView, at point: NSPoint) throws {
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            let event = try #require(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                modifierFlags: self == .command ? .command : [], timestamp: 0,
                windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 0))
            if self == .middle {
                let pointer = try #require(event.cgEvent)
                pointer.setIntegerValueField(.mouseEventButtonNumber, value: 2)
                return try #require(NSEvent(cgEvent: pointer))
            }
            return event
        }
        if self == .command {
            view.mouseDown(with: try event(.leftMouseDown))
            view.mouseUp(with: try event(.leftMouseUp))
        } else {
            view.otherMouseDown(with: try event(.otherMouseDown))
            view.otherMouseUp(with: try event(.otherMouseUp))
        }
    }
}

private struct NavigationTabCase: Sendable {
    let placement: String
    let switchToTab: Bool
    let input: NavigationTabInput
    static let all = ["afterCurrent", "end"].flatMap { placement in
        [false, true].flatMap { switchToTab in
            NavigationTabInput.allCases.map { Self(placement: placement, switchToTab: switchToTab, input: $0) }
        }
    }
}

private struct NavigationSourceState: Equatable {
    let saved: Data
    let history: NavigationHistory
    let companionActive: Bool
    let primaryEntries: [URL]
    let primarySelection: [URL]
    let companionEntries: [URL]
    let companionSelection: [URL]
    let companionBack: [String?]
    let companionForward: [String?]
    let sidebarSelection: IndexSet
    let sidebarTag: String?

    @MainActor init(_ source: ExplorerWindow) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        saved = try encoder.encode(source.saved)
        history = source.history
        companionActive = source.secondaryIsActive
        primaryEntries = source.browser.entries.map(\.url)
        primarySelection = source.browser.selected.map(\.url)
        companionEntries = source.companion?.browser.entries.map(\.url) ?? []
        companionSelection = source.companion?.browser.selected.map(\.url) ?? []
        companionBack = source.companion?.address.historyMenu(in: .back).items.map(\.toolTip) ?? []
        companionForward = source.companion?.address.historyMenu(in: .forward).items.map(\.toolTip) ?? []
        sidebarSelection = source.sidebar.outline.selectedRowIndexes
        sidebarTag = source.sidebar.selectedTag
    }
}

extension AppKitWindowTests {
@Suite @MainActor
struct NavigationWindowTests {
    @Test(arguments: NavigationTabCase.all)
    fileprivate func homeTabGestureHonorsPolicyWhileCompanionIsActive(_ policy: NavigationTabCase) async throws {
        let fixture = try HomeMenuFixture(); defer { try? fixture.cleanup() }
        let destination = try fixture.folder("Destination"), other = try fixture.folder("Companion")
        UserDefaults.standard.set([destination.path], forKey: "favorites")
        UserDefaults.standard.set(policy.placement, forKey: "newTabPlacement")
        UserDefaults.standard.set(policy.switchToTab, forKey: "switchToNewTab")
        let source = fixture.window()
        _ = homeHistory(source, previous: other, next: destination)
        source.openCompanion(other)
        let pane = try #require(source.companion)
        try await companionHomeCompletion(pane, at: other).wait()
        pane.browser.select(urls: [other.appendingPathComponent("marker.txt")])
        source.secondaryIsActive = true
        let tail = fixture.window(); tail.group = source.group
        let unrelated = fixture.window()
        fixture.application.selectWindow(try #require(source.window))
        source.window?.contentView?.layoutSubtreeIfNeeded()
        let before = try NavigationSourceState(source)
        let button = try homeLocationButton(destination, in: source.browser.home)
        #expect(!button.bounds.isEmpty)
        try policy.input.click(button, at: NSPoint(x: button.bounds.midX, y: button.bounds.midY))

        let opened = try #require(fixture.application.controllers.first { $0 !== source && $0 !== tail && $0 !== unrelated })
        let expected = policy.placement == "afterCurrent" ? [source.id, opened.id, tail.id, unrelated.id]
                                                         : [source.id, tail.id, unrelated.id, opened.id]
        #expect(fixture.application.controllers.map(\.id) == expected)
        #expect(opened.group == source.group)
        #expect(opened.window?.isVisible == policy.switchToTab)
        #expect(source.window?.isVisible == !policy.switchToTab)
        #expect(fixture.application.selectedTabs[source.group] == (policy.switchToTab ? opened.id : source.id))
        try await primaryHomeCompletion(opened, at: destination).wait()
        #expect(opened.history.current == destination)
        #expect(opened.options.query.isEmpty && opened.options.tag == nil)
        #expect(source.browser.showingHome)
        #expect(try NavigationSourceState(source) == before)
    }

    @Test(arguments: NavigationTabCase.all, [false, true])
    fileprivate func sidebarTabGesturePreservesCurrentFolderOrTagAndBothPaneSelections(_ policy: NavigationTabCase, _ selectedTag: Bool) async throws {
        let fixture = try HomeMenuFixture(); defer { try? fixture.cleanup() }
        let primary = try fixture.folder("Primary"), other = try fixture.folder("Companion")
        let destination = try fixture.folder("Destination")
        let marker = other.appendingPathComponent("marker.txt")
        try FileTags.write([FileTag("Blue")], to: marker)
        UserDefaults.standard.set([primary.path, other.path, destination.path], forKey: "favorites")
        UserDefaults.standard.set(policy.placement, forKey: "newTabPlacement")
        UserDefaults.standard.set(policy.switchToTab, forKey: "switchToNewTab")
        let source = fixture.window()
        let primaryReady = primaryHomeCompletion(source, at: primary)
        source.navigate(primary)
        try await primaryReady.wait()
        source.browser.select(urls: [primary.appendingPathComponent("marker.txt")])
        var companionOptions = BrowseOptions()
        companionOptions.query = "marker"
        companionOptions.tag = selectedTag ? "Blue" : nil
        source.openCompanion(other, restoring: companionOptions)
        let pane = try #require(source.companion)
        try await companionHomeCompletion(pane, at: other).wait()
        pane.browser.select(urls: [marker])
        source.secondaryIsActive = true
        let tail = fixture.window(); tail.group = source.group
        let unrelated = fixture.window()
        fixture.application.selectWindow(try #require(source.window))
        source.window?.contentView?.layoutSubtreeIfNeeded()
        let outline = source.sidebar.outline
        let selected = try #require(outline.item(atRow: outline.selectedRow) as? FolderNode)
        if selectedTag { #expect(selected.tag?.name == "Blue") }
        else { #expect(selected.url == other) }
        let before = try NavigationSourceState(source)
        let row = try #require((0..<outline.numberOfRows).first { (outline.item(atRow: $0) as? FolderNode)?.url == destination })
        let frame = outline.rect(ofRow: row)
        try policy.input.click(outline, at: NSPoint(x: frame.midX, y: frame.midY))

        let opened = try #require(fixture.application.controllers.first { $0 !== source && $0 !== tail && $0 !== unrelated })
        let expected = policy.placement == "afterCurrent" ? [source.id, opened.id, tail.id, unrelated.id]
                                                         : [source.id, tail.id, unrelated.id, opened.id]
        #expect(fixture.application.controllers.map(\.id) == expected)
        #expect(opened.group == source.group)
        #expect(opened.window?.isVisible == policy.switchToTab)
        #expect(source.window?.isVisible == !policy.switchToTab)
        #expect(fixture.application.selectedTabs[source.group] == (policy.switchToTab ? opened.id : source.id))
        try await primaryHomeCompletion(opened, at: destination).wait()
        #expect(opened.history.current == destination)
        #expect(opened.options.query.isEmpty && opened.options.tag == nil)
        #expect(try NavigationSourceState(source) == before)
    }
}
}
