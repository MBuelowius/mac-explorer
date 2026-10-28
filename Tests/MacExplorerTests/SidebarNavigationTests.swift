import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

private struct SidebarPaneState: Equatable {
    let location: URL?
    let options: BrowseOptions
    let selection: [URL]
    let entries: [URL]
    let back: [String?]
    let forward: [String?]

    @MainActor init(location: URL?, options: BrowseOptions, browser: FileBrowser, address: AddressBar) {
        self.location = location
        self.options = options
        selection = browser.selected.map(\.url)
        entries = browser.entries.map(\.url)
        back = address.historyMenu(in: .back).items.map(\.toolTip)
        forward = address.historyMenu(in: .forward).items.map(\.toolTip)
    }
}

@MainActor
private final class SidebarNavigationFixture {
    let root: URL
    let primary: URL
    let secondary: URL
    let favorite: URL
    let folder: URL
    let volume: URL
    let controller: ExplorerWindow
    let window: NSWindow
    private let application: NSApplication
    private let previousDelegate: (any NSApplicationDelegate)?
    private let delegate: ExplorerApp
    private let suite: String
    private let defaults: UserDefaults
    private static let standardKeys = ["recentFolders", "tagNames", "tagColors", "sidebar.sections.hidden",
                                      "fileCommandOrder", "hiddenFileCommandIDs", "hiddenFileCommands"]
    private let previousStandardValues: [String: Any]
    private var completion: CheckedContinuation<Void, Never>?

    init() throws {
        let suite = "SidebarNavigation-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(false, forKey: "rememberFolderLayout")
        defaults.set(false, forKey: "adaptiveLayout")
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(suite, isDirectory: true)
        let primary = root.appendingPathComponent("primary", isDirectory: true)
        let secondary = root.appendingPathComponent("secondary", isDirectory: true)
        let favorite = root.appendingPathComponent("favorite", isDirectory: true)
        let folder = root.appendingPathComponent("folder", isDirectory: true)
        let volume = root.appendingPathComponent("volume", isDirectory: true)
        for directory in [primary, secondary, favorite, folder, volume] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: directory.appendingPathComponent("keep.txt"))
        }
        previousStandardValues = Dictionary(uniqueKeysWithValues: Self.standardKeys.compactMap { key in
            UserDefaults.standard.object(forKey: key).map { (key, $0) }
        })
        UserDefaults.standard.set([String](), forKey: "sidebar.sections.hidden")
        let application = NSApplication.shared
        let previousDelegate = application.delegate
        let delegate = ExplorerApp()
        application.delegate = delegate
        let controller = ExplorerWindow(layoutDefaults: defaults)
        let window = controller.window!
        self.suite = suite
        self.defaults = defaults
        self.root = root
        self.primary = primary
        self.secondary = secondary
        self.favorite = favorite
        self.folder = folder
        self.volume = volume
        self.application = application
        self.previousDelegate = previousDelegate
        self.delegate = delegate
        self.controller = controller
        self.window = window
        window.isReleasedWhenClosed = false
        controller.sidebar.favorites = [primary, secondary, favorite, folder]
        controller.sidebar.volumes = [MountedVolume(url: volume)]
        controller.sidebar.reload()
        let selectionChanged = controller.browser.selectionChanged
        controller.browser.selectionChanged = { [weak self] entries in
            selectionChanged?(entries)
            // Each fixture directory has one entry, so its display is the final reader snapshot.
            self?.finishNavigation()
        }
    }

    func cleanup() {
        controller.showHome()
        controller.companion?.stop()
        controller.companion?.address.current = nil
        controller.sidebar.outline.cancelSpring?()
        controller.headerTabs.stopTracking()
        window.delegate = nil
        controller.close()
        application.delegate = previousDelegate
        for key in Self.standardKeys {
            if let value = previousStandardValues[key] { UserDefaults.standard.set(value, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        defaults.removePersistentDomain(forName: suite)
        do { try FileManager.default.removeItem(at: root) }
        catch { Issue.record(error) }
    }

    func completedNavigation(_ action: () -> Void) async throws {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                precondition(completion == nil)
                completion = continuation
                if Task.isCancelled { finishNavigation() }
                else { action() }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finishNavigation() }
        }
        try Task.checkCancellation()
    }

    private func finishNavigation() {
        let pending = completion
        completion = nil
        pending?.resume()
    }

    func preparePrimary() async throws {
        try await completedNavigation { controller.navigate(primary) }
        controller.options.sort = .size
        controller.options.ascending = false
        controller.options.showHidden = true
        controller.options.recursive = true
        let search = try #require(controller.address.search)
        try await completedNavigation { search("keep") }
        controller.browser.select(urls: [primary.appendingPathComponent("keep.txt")])
        #expect(controller.browser.selected.count == 1)
    }

    func openCompanion() async throws -> CompanionPane {
        controller.openCompanion(secondary)
        let pane = try #require(controller.companion)
        let changed = pane.changed
        pane.changed = { [weak self] in
            changed?()
            self?.finishNavigation()
        }
        // openCompanion queues its reader task; the main actor cannot deliver it before this waiter is armed.
        try await completedNavigation {}
        return pane
    }

    func prepareCompanion(_ pane: CompanionPane) async throws {
        pane.options.sort = .modified
        pane.options.ascending = false
        pane.options.showHidden = true
        pane.options.recursive = true
        let search = try #require(pane.address.search)
        try await completedNavigation { search("keep") }
        pane.browser.select(urls: [secondary.appendingPathComponent("keep.txt")])
        #expect(pane.browser.selected.count == 1)
    }

    var primaryState: SidebarPaneState {
        SidebarPaneState(location: controller.history.current, options: controller.options,
                         browser: controller.browser, address: controller.address)
    }

    func companionState(_ pane: CompanionPane) -> SidebarPaneState {
        SidebarPaneState(location: pane.location, options: pane.options, browser: pane.browser, address: pane.address)
    }

    var selectedRow: FolderNode? {
        controller.sidebar.outline.item(atRow: controller.sidebar.outline.selectedRow) as? FolderNode
    }
}

@Suite(.serialized, .timeLimit(.minutes(1))) @MainActor
struct SidebarNavigationTests {
    @Test func activeCompanionFavoriteFolderAndVolumeLeavePrimaryUntouched() async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        try await fixture.preparePrimary()
        let pane = try await fixture.openCompanion()
        try await fixture.prepareCompanion(pane)
        let controller = fixture.controller
        let primary = fixture.primaryState
        let history = controller.history
        let searchText = controller.search.searchField.stringValue
        let open = try #require(controller.sidebar.navigate)
        #expect(fixture.window.makeFirstResponder(controller.sidebar.outline))

        for destination in [fixture.favorite, fixture.folder, fixture.volume] {
            try await fixture.completedNavigation { open(destination) }
            #expect(pane.location == destination)
            #expect(pane.browser.entries.map(\.url) == [destination.appendingPathComponent("keep.txt")])
            #expect(pane.options.query.isEmpty)
            #expect(controller.secondaryIsActive)
            #expect(controller.commandBrowser === pane.browser)
            #expect(controller.commandLocation == destination)
            #expect(fixture.selectedRow?.url == destination)
            #expect(fixture.primaryState == primary)
            #expect(controller.history == history)
            #expect(controller.search.searchField.stringValue == searchText)
            #expect(fixture.window.firstResponder === controller.sidebar.outline)
        }
    }

    @Test func activePrimaryFavoriteLeavesCompanionUntouched() async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        try await fixture.preparePrimary()
        let pane = try await fixture.openCompanion()
        try await fixture.prepareCompanion(pane)
        let companion = fixture.companionState(pane)
        let controller = fixture.controller
        controller.secondaryIsActive = false
        let open = try #require(controller.sidebar.navigate)

        try await fixture.completedNavigation { open(fixture.favorite) }

        #expect(controller.history.current == fixture.favorite)
        #expect(controller.browser.entries.map(\.url) == [fixture.favorite.appendingPathComponent("keep.txt")])
        #expect(controller.options.query.isEmpty)
        #expect(!controller.secondaryIsActive)
        #expect(controller.commandBrowser === controller.browser)
        #expect(controller.commandLocation == fixture.favorite)
        #expect(fixture.selectedRow?.url == fixture.favorite)
        #expect(fixture.companionState(pane) == companion)
    }

    @Test func homeActivatesPrimaryDashboardAndKeepsCompanionIntact() async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        try await fixture.preparePrimary()
        let pane = try await fixture.openCompanion()
        try await fixture.prepareCompanion(pane)
        let companion = fixture.companionState(pane)
        let controller = fixture.controller
        var expectedHistory = controller.history
        expectedHistory.visitHome()
        let open = try #require(controller.sidebar.navigate)

        open(nil)

        #expect(!controller.secondaryIsActive)
        #expect(controller.commandBrowser === controller.browser)
        #expect(controller.commandLocation == nil)
        #expect(controller.browser.showingHome)
        #expect(!pane.browser.showingHome)
        #expect(controller.history == expectedHistory)
        #expect(controller.search.searchField.stringValue.isEmpty)
        #expect(!controller.search.searchField.isEnabled)
        #expect(fixture.selectedRow?.title == "Home")
        #expect(fixture.companionState(pane) == companion)
        #expect(controller.validateMenuItem(NSMenuItem(title: "Back", action: #selector(ExplorerWindow.goBack(_:)), keyEquivalent: "")))
        #expect(!controller.validateMenuItem(NSMenuItem(title: "New Folder", action: #selector(ExplorerWindow.newFolder(_:)), keyEquivalent: "")))
    }

    @Test func missingCompanionFallsBackToPrimaryAndRepairsActiveState() async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        try await fixture.preparePrimary()
        let controller = fixture.controller
        controller.secondaryIsActive = true
        let open = try #require(controller.sidebar.navigate)

        try await fixture.completedNavigation { open(fixture.favorite) }

        #expect(controller.companion == nil)
        #expect(!controller.secondaryIsActive)
        #expect(controller.history.current == fixture.favorite)
        #expect(controller.commandLocation == fixture.favorite)
        #expect(controller.commandBrowser === controller.browser)
        #expect(fixture.selectedRow?.url == fixture.favorite)
        #expect(controller.validateMenuItem(NSMenuItem(title: "Back", action: #selector(ExplorerWindow.goBack(_:)), keyEquivalent: "")))
    }

    @Test func backForwardAndHistoryMenusStayIndependentAfterSidebarNavigation() async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        try await fixture.preparePrimary()
        let pane = try await fixture.openCompanion()
        let controller = fixture.controller
        let open = try #require(controller.sidebar.navigate)
        let primary = fixture.primaryState
        let primaryHistory = controller.history
        pane.activate?()

        try await fixture.completedNavigation { open(fixture.favorite) }
        #expect(pane.address.historyMenu(in: .back).items.map(\.toolTip) == [fixture.secondary.path])
        try await fixture.completedNavigation { controller.goBack(nil) }
        #expect(pane.location == fixture.secondary)
        #expect(fixture.selectedRow?.url == fixture.secondary)
        #expect(controller.validateMenuItem(NSMenuItem(title: "Forward", action: #selector(ExplorerWindow.goForward(_:)), keyEquivalent: "")))
        try await fixture.completedNavigation { controller.goForward(nil) }
        #expect(pane.location == fixture.favorite)
        #expect(fixture.selectedRow?.url == fixture.favorite)
        #expect(fixture.primaryState == primary)
        #expect(controller.history == primaryHistory)
        let companion = fixture.companionState(pane)

        controller.secondaryIsActive = false
        try await fixture.completedNavigation { open(fixture.folder) }
        try await fixture.completedNavigation { controller.goBack(nil) }
        #expect(controller.history.current == fixture.primary)
        #expect(fixture.selectedRow?.url == fixture.primary)
        try await fixture.completedNavigation { controller.goForward(nil) }
        #expect(controller.history.current == fixture.folder)
        #expect(fixture.selectedRow?.url == fixture.folder)
        #expect(fixture.companionState(pane) == companion)

        let secondaryBack = pane.address.historyMenu(in: .back)
        try #require(secondaryBack.items.first?.action != nil)
        try await fixture.completedNavigation { secondaryBack.performActionForItem(at: 0) }
        #expect(controller.secondaryIsActive)
        #expect(pane.location == fixture.secondary)
        #expect(controller.history.current == fixture.folder)
        #expect(fixture.selectedRow?.url == fixture.secondary)
        let secondaryForward = pane.address.historyMenu(in: .forward)
        #expect(secondaryForward.items.map(\.toolTip) == [fixture.favorite.path])

        let primaryBack = controller.address.historyMenu(in: .back)
        try #require(primaryBack.items.first?.action != nil)
        try await fixture.completedNavigation { primaryBack.performActionForItem(at: 0) }
        #expect(!controller.secondaryIsActive)
        #expect(controller.history.current == fixture.primary)
        #expect(fixture.selectedRow?.url == fixture.primary)
        #expect(pane.location == fixture.secondary)
        #expect(pane.address.historyMenu(in: .forward).items.map(\.toolTip) == [fixture.favorite.path])
    }
}
