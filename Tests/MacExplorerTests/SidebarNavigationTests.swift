import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

private struct SidebarPaneState: Equatable {
    let location: URL?
    let options: BrowseOptions
    let searchText: String
    let viewMode: String
    let grouping: String
    let iconSize: CGFloat
    let selection: [URL]
    let entries: [URL]
    let back: [String?]
    let forward: [String?]

    @MainActor init(location: URL?, options: BrowseOptions, searchText: String, browser: FileBrowser, address: AddressBar) {
        self.location = location
        self.options = options
        self.searchText = searchText
        viewMode = browser.viewMode.rawValue
        grouping = browser.iconGrouping.rawValue
        iconSize = browser.iconSize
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
    let missing: URL
    let controller: ExplorerWindow
    let window: NSWindow
    private let application: NSApplication
    private let previousDelegate: (any NSApplicationDelegate)?
    private let delegate: ExplorerApp
    private let suite: String
    private let defaults: UserDefaults
    private static let standardKeys = ["favorites", "recent", "recentFolders", "tagNames", "tagColors",
                                      "sidebar.sections.hidden", "sidebar.sections.order", "adaptiveLayout", "adaptiveFolderLayouts",
                                      "showPreviewPane", "compactRows", "fileCommandOrder", "hiddenFileCommandIDs", "hiddenFileCommands"]
    private let previousStandardValues: [String: Any]
    private var completion: CheckedContinuation<Void, any Error>?

    init(savedTab: ((URL) throws -> SavedTab)? = nil) throws {
        let suite = "SidebarNavigation-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.set(false, forKey: "rememberFolderLayout")
        defaults.set(false, forKey: "adaptiveLayout")
        let root = try AppKitWindowTests.temporaryRoot(suite)
        let primary = root.appendingPathComponent("primary", isDirectory: true)
        let secondary = root.appendingPathComponent("secondary", isDirectory: true)
        let favorite = root.appendingPathComponent("favorite", isDirectory: true)
        let folder = root.appendingPathComponent("folder", isDirectory: true)
        let volume = root.appendingPathComponent("volume", isDirectory: true)
        let missing = root.appendingPathComponent("missing", isDirectory: true)
        for directory in [primary, secondary, favorite, folder, volume] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data("fixture".utf8).write(to: directory.appendingPathComponent("keep.txt"))
        }
        for (directory, tag) in [(primary, "Red"), (secondary, "Blue")] {
            let file = directory.appendingPathComponent("keep.txt")
            try FileTags.write([FileTag(tag)], to: file)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 4_000_000_000)], ofItemAtPath: file.path)
        }
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)],
                                              ofItemAtPath: favorite.appendingPathComponent("keep.txt").path)
        let saved = try savedTab?(secondary)
        previousStandardValues = Dictionary(uniqueKeysWithValues: Self.standardKeys.compactMap { key in
            UserDefaults.standard.object(forKey: key).map { (key, $0) }
        })
        for key in Self.standardKeys { UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set([primary, secondary, favorite, folder, missing].map(\.path), forKey: "favorites")
        let application = NSApplication.shared
        let previousDelegate = application.delegate
        let delegate = ExplorerApp()
        application.delegate = delegate
        let controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, gitReader: { _ in nil })
        let window = controller.window!
        self.suite = suite
        self.defaults = defaults
        self.root = root
        self.primary = primary
        self.secondary = secondary
        self.favorite = favorite
        self.folder = folder
        self.volume = volume
        self.missing = missing
        self.application = application
        self.previousDelegate = previousDelegate
        self.delegate = delegate
        self.controller = controller
        self.window = window
        window.isReleasedWhenClosed = false
        controller.sidebar.volumes = [MountedVolume(url: volume)]
        controller.sidebar.reload()
        let selectionChanged = controller.browser.selectionChanged
        controller.browser.selectionChanged = { [weak self] entries in
            selectionChanged?(entries)
            // Primary fixtures stay below the reader's partial-listing threshold.
            self?.finishNavigation()
        }
    }

    func cleanup() {
        finishNavigation(throwing: CancellationError())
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

    func completedNavigation(_ action: () throws -> Void) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                precondition(completion == nil)
                completion = continuation
                if Task.isCancelled { finishNavigation(throwing: CancellationError()) }
                else {
                    do { try action() }
                    catch { finishNavigation(throwing: error) }
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finishNavigation(throwing: CancellationError()) }
        }
        try Task.checkCancellation()
    }

    private func finishNavigation(throwing error: (any Error)? = nil) {
        let pending = completion
        completion = nil
        if let error { pending?.resume(throwing: error) }
        else { pending?.resume() }
    }

    func failedCompanionNavigation(_ pane: CompanionPane, _ action: () throws -> Void) async throws -> any Error {
        let previous = pane.reportError
        var failure: (any Error)?
        pane.reportError = { [weak self] error in
            failure = error
            self?.finishNavigation()
        }
        defer { pane.reportError = previous }
        try await completedNavigation(action)
        return try #require(failure)
    }

    func cancelAfterFirstCompanionListing(_ pane: CompanionPane, _ action: () throws -> Void) async throws {
        let previous = pane.selectionChanged
        pane.selectionChanged = { [weak self, weak pane] entries in
            previous?(entries)
            pane?.stop()
            self?.finishNavigation()
        }
        defer { pane.selectionChanged = previous }
        try await completedNavigation(action)
    }

    func selectDestination(_ url: URL?) throws {
        let outline = controller.sidebar.outline
        let row = try #require((0..<outline.numberOfRows).first {
            guard let node = outline.item(atRow: $0) as? FolderNode else { return false }
            return !node.section && node.tag == nil && !node.allTags && node.url?.standardizedFileURL.path == url?.standardizedFileURL.path
        })
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    func selectTag(_ tag: String?) throws {
        let outline = controller.sidebar.outline
        let row = try #require((0..<outline.numberOfRows).first {
            guard let node = outline.item(atRow: $0) as? FolderNode else { return false }
            return tag.map { node.tag?.name == $0 } ?? node.allTags
        })
        outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
    }

    func companionSearch(_ pane: CompanionPane) throws -> PaneSearchField {
        try #require(pane.view.subviews.compactMap { $0 as? NSStackView }
            .flatMap(\.arrangedSubviews).compactMap { $0 as? PaneSearchField }.first)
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
        return try await waitForInitialCompanionListing()
    }

    func waitForInitialCompanionListing() async throws -> CompanionPane {
        let pane = try #require(controller.companion)
        let changed = pane.changed
        pane.changed = { [weak self] in
            changed?()
            self?.finishNavigation()
        }
        // Initial reads cannot deliver a main-actor snapshot before this waiter is armed.
        try await completedNavigation {}
        return pane
    }

    func prepareCompanion(_ pane: CompanionPane) async throws {
        pane.options.sort = .modified
        pane.options.ascending = false
        pane.options.showHidden = true
        pane.options.foldersFirst = false
        pane.options.recursive = true
        let search = try #require(pane.address.search)
        try await completedNavigation { search("keep") }
        pane.browser.select(urls: [secondary.appendingPathComponent("keep.txt")])
        #expect(pane.browser.selected.count == 1)
    }

    var primaryState: SidebarPaneState {
        SidebarPaneState(location: controller.history.current, options: controller.options, searchText: controller.search.searchField.stringValue,
                         browser: controller.browser, address: controller.address)
    }

    func companionState(_ pane: CompanionPane) throws -> SidebarPaneState {
        SidebarPaneState(location: pane.location, options: pane.options, searchText: try companionSearch(pane).stringValue,
                         browser: pane.browser, address: pane.address)
    }

    var selectedRow: FolderNode? {
        controller.sidebar.outline.item(atRow: controller.sidebar.outline.selectedRow) as? FolderNode
    }
}

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct SidebarNavigationTests {
    @Test func sidebarSelectionUsesTheSameURLStandardizationAsHistory() throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        let spelling = fixture.primary.appendingPathComponent(".", isDirectory: true)
        let sidebar = fixture.controller.sidebar
        sidebar.favorites = [spelling]
        sidebar.reload()
        var dispatched = 0
        sidebar.navigate = { _ in dispatched += 1 }
        sidebar.select(fixture.primary)
        #expect(fixture.selectedRow?.url?.standardizedFileURL == fixture.primary.standardizedFileURL)
        #expect(fixture.selectedRow?.url == spelling)
        #expect(dispatched == 0)
        sidebar.select(nil)
        #expect(fixture.selectedRow?.title == "Home")
        #expect(dispatched == 0)
    }

    @Test(arguments: [false, true])
    func menuTagsAndSearchFocusKeepSidebarWithTheActivePane(_ secondary: Bool) async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        try await fixture.preparePrimary()
        let pane = try await fixture.openCompanion()
        try await fixture.prepareCompanion(pane)
        let controller = fixture.controller
        let primaryBefore = fixture.primaryState
        let companionBefore = try fixture.companionState(pane)
        let search = secondary ? try fixture.companionSearch(pane) : controller.search.searchField
        #expect(fixture.window.makeFirstResponder(search))
        #expect(controller.secondaryIsActive == secondary)
        let tag = secondary ? "Blue" : "Red"
        let item = NSMenuItem(title: tag, action: #selector(ExplorerWindow.filterTag(_:)), keyEquivalent: "")
        item.representedObject = tag
        try await fixture.completedNavigation { controller.filterTag(item) }
        #expect(fixture.selectedRow?.tag?.name == tag)
        controller.locationsChanged()
        #expect(fixture.selectedRow?.tag?.name == tag)
        if secondary { #expect(fixture.primaryState == primaryBefore) }
        else { #expect(try fixture.companionState(pane) == companionBefore) }
        let otherSearch = secondary ? controller.search.searchField : try fixture.companionSearch(pane)
        #expect(fixture.window.makeFirstResponder(otherSearch))
        #expect(fixture.selectedRow?.url == (secondary ? fixture.primary : fixture.secondary))
        #expect(fixture.window.makeFirstResponder(search))
        #expect(fixture.selectedRow?.tag?.name == tag)
    }

    @Test(arguments: [false, true])
    func restoredCompanionFirstListingRetainsSavedOptionsAndLayout(_ paneVertical: Bool) async throws {
        var options = BrowseOptions()
        options.sort = .size
        options.ascending = false
        options.showHidden = true
        options.foldersFirst = false
        options.query = "keep"
        options.recursive = true
        options.kind = .documents
        options.modifiedWithinDays = 1
        options.tag = "Blue"
        let fixture = try SidebarNavigationFixture { secondary in
            let nested = secondary.appendingPathComponent("nested", isDirectory: true)
            let matchingFolder = secondary.appendingPathComponent("keep-folder", isDirectory: true)
            for directory in [nested, matchingFolder] {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            }
            let recent = Date(timeIntervalSince1970: 4_000_000_000)
            for (file, size, tag, modified) in [
                (secondary.appendingPathComponent(".keep-hidden.txt"), 40, "Blue", recent),
                (nested.appendingPathComponent("keep-nested.txt"), 20, "Blue", recent),
                (secondary.appendingPathComponent("other.txt"), 70, "Blue", recent),
                (secondary.appendingPathComponent("keep-red.txt"), 80, "Red", recent),
                (secondary.appendingPathComponent("keep-old.txt"), 90, "Blue", Date(timeIntervalSince1970: 1)),
                (secondary.appendingPathComponent("keep-image.png"), 100, "Blue", recent)
            ] {
                try Data(repeating: 1, count: size).write(to: file)
                try FileTags.write([FileTag(tag)], to: file)
                try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
            }
            try FileTags.write([FileTag("Blue")], to: matchingFolder)
            try FileManager.default.setAttributes([.modificationDate: recent], ofItemAtPath: matchingFolder.path)
            return SavedTab(path: nil, options: BrowseOptions(), icons: false, companionPath: secondary.path,
                            companionViewMode: "list", companionOptions: options, companionIconSize: 60,
                            companionIconGrouping: "size", paneVertical: paneVertical)
        }
        defer { fixture.cleanup() }
        let controller = fixture.controller
        let pending = try #require(controller.companion)
        #expect(pending.location == nil)
        #expect(pending.options == options)
        let primary = fixture.primaryState

        let pane = try await fixture.waitForInitialCompanionListing()

        #expect(pane.location == fixture.secondary)
        #expect(pane.options == options)
        #expect(try fixture.companionSearch(pane).stringValue == "keep")
        #expect(pane.browser.entries.map(\.url) == [
            fixture.secondary.appendingPathComponent(".keep-hidden.txt"),
            fixture.secondary.appendingPathComponent("nested/keep-nested.txt"),
            fixture.secondary.appendingPathComponent("keep.txt")
        ])
        #expect(pane.browser.status.stringValue == "3 items")
        #expect(pane.browser.viewMode == .list)
        #expect(pane.browser.iconGrouping == .size)
        #expect(pane.browser.iconSize == 60)
        #expect(controller.paneSplit.splitView.isVertical == paneVertical)
        #expect(!pane.canGoBack && !pane.canGoForward)
        #expect(fixture.primaryState == primary)
        #expect(!controller.secondaryIsActive)
        let saved = controller.saved
        #expect(saved.companionPath == fixture.secondary.path)
        #expect(saved.companionOptions == options)
        #expect(saved.companionViewMode == "list")
        #expect(saved.companionIconGrouping == "size")
        #expect(saved.companionIconSize == 60)
        #expect(saved.paneVertical == paneVertical)
        #expect(fixture.window.makeFirstResponder(try fixture.companionSearch(pane)))
        #expect(fixture.selectedRow?.tag?.name == "Blue")
    }

    @Test func restoredCompanionWithoutSavedOptionsUsesDefaults() async throws {
        let fixture = try SidebarNavigationFixture { secondary in
            SavedTab(path: nil, options: BrowseOptions(), icons: false, companionPath: secondary.path)
        }
        defer { fixture.cleanup() }

        let pane = try await fixture.waitForInitialCompanionListing()

        #expect(pane.location == fixture.secondary)
        #expect(pane.options == BrowseOptions())
        #expect(try fixture.companionSearch(pane).stringValue.isEmpty)
        #expect(pane.browser.entries.map(\.url) == [fixture.secondary.appendingPathComponent("keep.txt")])
        #expect(!pane.canGoBack && !pane.canGoForward)
        #expect(fixture.controller.paneSplit.splitView.isVertical)
        #expect(!fixture.controller.secondaryIsActive)
    }

    @Test func newCompanionStartsWithDefaultOptions() async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        try await fixture.preparePrimary()
        fixture.controller.options.kind = .documents
        fixture.controller.options.modifiedWithinDays = 1
        fixture.controller.options.tag = "Red"
        let primary = fixture.primaryState

        let pane = try await fixture.openCompanion()

        #expect(pane.location == fixture.secondary)
        #expect(pane.options == BrowseOptions())
        #expect(try fixture.companionSearch(pane).stringValue.isEmpty)
        #expect(pane.browser.entries.map(\.url) == [fixture.secondary.appendingPathComponent("keep.txt")])
        #expect(!pane.tagSelectionActive)
        #expect(!pane.canGoBack && !pane.canGoForward)
        #expect(fixture.primaryState == primary)
        #expect(!fixture.controller.secondaryIsActive)
    }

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
        let companion = try fixture.companionState(pane)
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
        #expect(try fixture.companionState(pane) == companion)
    }

    @Test func homeActivatesPrimaryDashboardAndKeepsCompanionIntact() async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        try await fixture.preparePrimary()
        let pane = try await fixture.openCompanion()
        try await fixture.prepareCompanion(pane)
        try await fixture.completedNavigation { try fixture.selectTag("Blue") }
        let companion = try fixture.companionState(pane)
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
        #expect(try fixture.companionState(pane) == companion)
        #expect(controller.validateMenuItem(NSMenuItem(title: "Back", action: #selector(ExplorerWindow.goBack(_:)), keyEquivalent: "")))
        #expect(!controller.validateMenuItem(NSMenuItem(title: "New Folder", action: #selector(ExplorerWindow.newFolder(_:)), keyEquivalent: "")))
        pane.focusSearch()
        #expect(fixture.selectedRow?.tag?.name == "Blue")
        #expect(try fixture.companionState(pane) == companion)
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
        let companion = try fixture.companionState(pane)

        controller.secondaryIsActive = false
        try await fixture.completedNavigation { open(fixture.folder) }
        try await fixture.completedNavigation { controller.goBack(nil) }
        #expect(controller.history.current == fixture.primary)
        #expect(fixture.selectedRow?.url == fixture.primary)
        try await fixture.completedNavigation { controller.goForward(nil) }
        #expect(controller.history.current == fixture.folder)
        #expect(fixture.selectedRow?.url == fixture.folder)
        #expect(try fixture.companionState(pane) == companion)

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

    @Test(arguments: [KindFilter.documents, .images, .folders], [false, true])
    func companionDestinationResetsFiltersAtAcceptedListing(_ kind: KindFilter, _ revisit: Bool) async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        try await fixture.preparePrimary()
        let pane = try await fixture.openCompanion()
        try await fixture.prepareCompanion(pane)
        pane.options.kind = kind
        pane.options.modifiedWithinDays = 1
        let tag: String? = revisit ? nil : "Blue"
        let destination = revisit ? fixture.secondary : fixture.favorite
        try await fixture.completedNavigation { try fixture.selectTag(tag) }
        pane.browser.viewMode = .list
        pane.browser.iconGrouping = .size
        pane.browser.iconSize = 60
        let before = try fixture.companionState(pane)
        let primary = fixture.primaryState
        let search = try fixture.companionSearch(pane)
        #expect(search.stringValue == "keep")

        try await fixture.completedNavigation {
            try fixture.selectDestination(destination)
            // The reader cannot accept a listing until this main-actor action returns.
            #expect(try fixture.companionState(pane) == before)
            #expect(fixture.selectedRow?.tag?.name == tag)
            #expect(fixture.selectedRow?.allTags == revisit)
        }

        #expect(pane.location == destination)
        #expect(pane.browser.entries.map(\.url) == [destination.appendingPathComponent("keep.txt")])
        #expect(pane.options.query.isEmpty)
        #expect(!pane.options.recursive)
        #expect(pane.options.kind == .all)
        #expect(pane.options.modifiedWithinDays == nil)
        #expect(pane.options.tag == nil)
        #expect(search.stringValue.isEmpty)
        #expect(pane.options.sort == before.options.sort)
        #expect(pane.options.ascending == before.options.ascending)
        #expect(pane.options.showHidden == before.options.showHidden)
        #expect(pane.options.foldersFirst == before.options.foldersFirst)
        #expect(pane.browser.viewMode.rawValue == before.viewMode)
        #expect(pane.browser.iconGrouping.rawValue == before.grouping)
        #expect(pane.browser.iconSize == before.iconSize)
        #expect(fixture.selectedRow?.url == destination)
        #expect(fixture.primaryState == primary)
    }

    @Test func companionRefreshRetainsQueryFiltersHistoryAndTagRow() async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        try await fixture.preparePrimary()
        let pane = try await fixture.openCompanion()
        try await fixture.prepareCompanion(pane)
        pane.options.kind = .documents
        pane.options.modifiedWithinDays = 1
        try await fixture.completedNavigation { try fixture.selectTag("Blue") }
        let before = try fixture.companionState(pane)
        let primary = fixture.primaryState
        #expect(before.entries == [fixture.secondary.appendingPathComponent("keep.txt")])

        try await fixture.completedNavigation { fixture.controller.refreshActivePane(nil) }

        #expect(try fixture.companionState(pane) == before)
        #expect(fixture.primaryState == primary)
        #expect(fixture.selectedRow?.tag?.name == "Blue")
    }

    @Test(arguments: ["Blue", nil] as [String?])
    func tagRowsSurvivePaneActivationAndLocationRefresh(_ companionTag: String?) async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        try await fixture.preparePrimary()
        let primaryTag: String? = companionTag == nil ? "Red" : nil
        try await fixture.completedNavigation { try fixture.selectTag(primaryTag) }
        let pane = try await fixture.openCompanion()
        try await fixture.prepareCompanion(pane)
        try await fixture.completedNavigation { try fixture.selectTag(companionTag) }
        let companion = try fixture.companionState(pane)
        let controller = fixture.controller

        #expect(fixture.window.makeFirstResponder(controller.browser.table))
        controller.browser.select(urls: [fixture.primary.appendingPathComponent("keep.txt")])
        #expect(!controller.secondaryIsActive)
        #expect(fixture.selectedRow?.tag?.name == primaryTag)
        #expect(fixture.selectedRow?.allTags == (primaryTag == nil))
        let primary = fixture.primaryState
        controller.locationsChanged()
        #expect(fixture.selectedRow?.tag?.name == primaryTag)
        #expect(fixture.selectedRow?.allTags == (primaryTag == nil))
        try await fixture.completedNavigation { pane.refresh() }
        #expect(fixture.selectedRow?.tag?.name == primaryTag)
        #expect(fixture.selectedRow?.allTags == (primaryTag == nil))
        #expect(fixture.primaryState == primary)

        pane.focusSearch()
        #expect(controller.secondaryIsActive)
        #expect(fixture.selectedRow?.tag?.name == companionTag)
        #expect(fixture.selectedRow?.allTags == (companionTag == nil))
        controller.locationsChanged()
        #expect(fixture.selectedRow?.tag?.name == companionTag)
        #expect(fixture.selectedRow?.allTags == (companionTag == nil))
        try await fixture.completedNavigation { controller.refresh(nil) }
        #expect(controller.secondaryIsActive)
        #expect(fixture.selectedRow?.allTags == (companionTag == nil))
        #expect(fixture.selectedRow?.tag?.name == companionTag)
        #expect(fixture.primaryState == primary)
        #expect(try fixture.companionState(pane) == companion)
    }

    @Test(arguments: ["Blue", nil] as [String?])
    func missingCompanionFavoritePreservesSearchedStateAndSidebar(_ tag: String?) async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        try await fixture.preparePrimary()
        let pane = try await fixture.openCompanion()
        try await fixture.completedNavigation { pane.navigate(fixture.folder) }
        try await fixture.completedNavigation { pane.goBack() }
        try await fixture.prepareCompanion(pane)
        pane.options.kind = .documents
        pane.options.modifiedWithinDays = 1
        try await fixture.completedNavigation { try fixture.selectTag(tag) }
        let before = try fixture.companionState(pane)
        let primary = fixture.primaryState
        #expect(before.searchText == "keep")
        #expect(before.entries == [fixture.secondary.appendingPathComponent("keep.txt")])
        #expect(before.forward == [fixture.folder.path])

        let error = try await fixture.failedCompanionNavigation(pane) {
            try fixture.selectDestination(fixture.missing)
        }

        #expect((error as NSError).domain == NSCocoaErrorDomain)
        #expect((error as NSError).code == CocoaError.fileReadNoSuchFile.rawValue)
        #expect(pane.browser.status.stringValue == error.localizedDescription)
        #expect(try fixture.companionState(pane) == before)
        #expect(fixture.primaryState == primary)
        #expect(fixture.selectedRow?.tag?.name == tag)
        #expect(fixture.selectedRow?.allTags == (tag == nil))
        fixture.controller.locationsChanged()
        #expect(fixture.selectedRow?.tag?.name == tag)
        #expect(fixture.selectedRow?.allTags == (tag == nil))
    }

    @Test(arguments: ["Blue", nil] as [String?])
    func cancelledCompanionDestinationCannotCommitOptionsOrSelection(_ tag: String?) async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        try await fixture.preparePrimary()
        let pane = try await fixture.openCompanion()
        try await fixture.completedNavigation { pane.navigate(fixture.folder) }
        try await fixture.completedNavigation { pane.goBack() }
        try await fixture.prepareCompanion(pane)
        pane.options.kind = .documents
        pane.options.modifiedWithinDays = 1
        try await fixture.completedNavigation { try fixture.selectTag(tag) }
        let before = try fixture.companionState(pane)
        let primary = fixture.primaryState
        var errors: [any Error] = []
        pane.reportError = { errors.append($0) }

        for destination in [fixture.favorite, fixture.missing] {
            try fixture.selectDestination(destination)
            pane.stop()
            #expect(try fixture.companionState(pane) == before)
            #expect(fixture.selectedRow?.tag?.name == tag)
            #expect(fixture.selectedRow?.allTags == (tag == nil))
            // A real refresh supplies the next accepted reader event after the cancelled request.
            try await fixture.completedNavigation { pane.refresh() }
            #expect(try fixture.companionState(pane) == before)
            #expect(fixture.selectedRow?.tag?.name == tag)
            #expect(fixture.selectedRow?.allTags == (tag == nil))
            #expect(errors.isEmpty)
            #expect(fixture.primaryState == primary)
        }
    }

    @Test func firstPartialListingCommitsDestinationBeforeCancellation() async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        for index in 0..<250 {
            try Data().write(to: fixture.favorite.appendingPathComponent("entry-\(index).txt"))
        }
        try await fixture.preparePrimary()
        let pane = try await fixture.openCompanion()
        try await fixture.prepareCompanion(pane)
        try await fixture.completedNavigation { try fixture.selectTag("Blue") }
        let primary = fixture.primaryState

        try await fixture.cancelAfterFirstCompanionListing(pane) {
            try fixture.selectDestination(fixture.favorite)
        }

        #expect(pane.location == fixture.favorite)
        #expect(pane.browser.entries.count == 250)
        #expect(pane.browser.entries.allSatisfy { $0.url.deletingLastPathComponent() == fixture.favorite })
        #expect(pane.options.query.isEmpty)
        #expect(pane.options.tag == nil)
        #expect(try fixture.companionSearch(pane).stringValue.isEmpty)
        #expect(pane.address.historyMenu(in: .back).items.map(\.toolTip) == [fixture.secondary.path])
        #expect(fixture.selectedRow?.url == fixture.favorite)
        #expect(fixture.primaryState == primary)
    }

    @Test func inactivePrimaryDestinationCompletionKeepsCompanionTagRow() async throws {
        let fixture = try SidebarNavigationFixture()
        defer { fixture.cleanup() }
        try await fixture.preparePrimary()
        try await fixture.completedNavigation { try fixture.selectTag("Red") }
        let pane = try await fixture.openCompanion()
        try await fixture.prepareCompanion(pane)
        try await fixture.completedNavigation { try fixture.selectTag("Blue") }
        let companion = try fixture.companionState(pane)
        let controller = fixture.controller

        try await fixture.completedNavigation {
            controller.secondaryIsActive = false
            controller.navigate(fixture.favorite)
            pane.focusSearch()
        }

        #expect(controller.history.current == fixture.favorite)
        #expect(controller.secondaryIsActive)
        #expect(fixture.selectedRow?.tag?.name == "Blue")
        #expect(try fixture.companionState(pane) == companion)
        #expect(fixture.window.makeFirstResponder(controller.browser.table))
        controller.browser.select(urls: [])
        #expect(fixture.selectedRow?.url == fixture.favorite)
    }
}
}
