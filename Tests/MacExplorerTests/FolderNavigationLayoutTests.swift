import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

private struct NavigationFolderLayout: Equatable {
    let view: FileBrowser.ViewMode
    let grouping: FileGrouping
    let direction: FileGroupDirection
    let dateUnit: FileGroupDateUnit
    let size: Double
    let sort: SortField
    let ascending: Bool

    static let source = Self(view: .icons, grouping: .dateCreated, direction: .ascending,
                             dateUnit: .month, size: 32, sort: .name, ascending: true)
    static let destination = Self(view: .list, grouping: .dateModified, direction: .descending,
                                  dateUnit: .day, size: 96, sort: .size, ascending: false)
    static let alternate = Self(view: .tiles, grouping: .folderPath, direction: .ascending,
                                dateUnit: .year, size: 80, sort: .path, ascending: true)
    static let session = Self(view: .tiles, grouping: .kind, direction: .descending,
                              dateUnit: .day, size: 64, sort: .created, ascending: false)

    var stored: [String: Any] {
        ["view": view.rawValue, "group": grouping.rawValue, "groupDirection": direction.rawValue,
         "groupDateUnit": dateUnit.rawValue, "size": size, "sort": sort.rawValue, "ascending": ascending]
    }
}

extension NavigationFolderLayout {
    @MainActor init(browser: FileBrowser, options: BrowseOptions) {
        self.init(view: browser.viewMode, grouping: browser.iconGrouping, direction: browser.groupDirection,
                  dateUnit: browser.groupDateUnit, size: Double(browser.iconSize), sort: options.sort, ascending: options.ascending)
    }
}

@MainActor
private func navigationLayoutViews(in view: NSView) -> [NSView] {
    [view] + view.subviews.flatMap { navigationLayoutViews(in: $0) }
}

private struct NavigationPickerState: Equatable {
    let view: String?
    let grouping: String?
    let direction: Int
    let dateUnit: String?
    let size: Double
    let hidden: Bool

    @MainActor init(_ controller: ExplorerWindow) throws {
        let picker = controller.makeLayoutPicker()
        picker.loadViewIfNeeded()
        let views = navigationLayoutViews(in: picker.view)
        view = views.compactMap { $0 as? NSButton }.first { $0.identifier != nil && $0.state == .on }?.identifier?.rawValue
        let popups = views.compactMap { $0 as? NSPopUpButton }
        grouping = try #require(popups.first { $0.accessibilityLabel() == "Group by" }).selectedItem?.representedObject as? String
        direction = try #require(popups.first { $0.accessibilityLabel() == "Group order" }).indexOfSelectedItem
        dateUnit = try #require(popups.first { $0.accessibilityLabel() == "Date unit" }).selectedItem?.representedObject as? String
        size = try #require(views.compactMap { $0 as? NSSlider }.first { $0.accessibilityLabel() == "Item size" }).doubleValue
        hidden = try #require(views.compactMap { $0 as? NSSwitch }.first { $0.accessibilityLabel() == "Show hidden files" }).state == .on
    }
}

private struct NavigationWindowState: Equatable {
    let history: NavigationHistory
    let address: URL?
    let options: BrowseOptions
    let layout: NavigationFolderLayout
    let query: String
    let entries: [FileEntry]
    let selected: [URL]
    let saved: Data
    let picker: NavigationPickerState
    let recentFolders: [String]

    @MainActor init(_ controller: ExplorerWindow) throws {
        history = controller.history
        address = controller.address.current
        options = controller.options
        layout = NavigationFolderLayout(browser: controller.browser, options: controller.options)
        query = controller.search.searchField.stringValue
        entries = controller.browser.entries
        selected = controller.browser.selected.map(\.url)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        saved = try encoder.encode(controller.saved)
        picker = try NavigationPickerState(controller)
        recentFolders = UserDefaults.standard.stringArray(forKey: "recentFolders") ?? []
    }
}

@MainActor
private final class FolderNavigationLayoutFixture {
    let root: URL
    let source: URL
    let destination: URL
    let alternate: URL
    let defaults: UserDefaults
    let delegate: ExplorerApp
    let controller: ExplorerWindow
    private let suite: String
    private let previousDelegate: (any NSApplicationDelegate)?
    private let preferences: [(String, Any?)]
    private var tasks: [Task<Void, Never>] = []

    static var filteredOptions: BrowseOptions {
        var options = BrowseOptions()
        options.showHidden = true
        options.foldersFirst = false
        options.query = "keep"
        options.recursive = true
        options.kind = .documents
        options.modifiedWithinDays = 1
        options.tag = "LayoutFixture"
        return options
    }

    init(destinationExists: Bool, destinationCount: Int, restoring: Bool) throws {
        let suite = "FolderNavigationLayout-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = try AppKitWindowTests.temporaryRoot(suite)
        let source = root.appendingPathComponent("A", isDirectory: true)
        let destination = root.appendingPathComponent("B", isDirectory: true)
        let alternate = root.appendingPathComponent("C", isDirectory: true)
        do {
            for directory in [source, alternate] + (destinationExists ? [destination] : []) {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
            }
            for index in 0..<2 {
                let file = source.appendingPathComponent("keep-\(index).txt")
                try Data(repeating: 65, count: 10 - index).write(to: file)
                try FileTags.write([FileTag("LayoutFixture")], to: file)
                try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 4_000_000_000)], ofItemAtPath: file.path)
            }
            if destinationExists {
                for index in 0..<destinationCount {
                    try Data(repeating: 66, count: index + 1).write(to: destination.appendingPathComponent("item-\(index).txt"))
                }
            }
            try Data([67]).write(to: alternate.appendingPathComponent("other.txt"))
        } catch {
            do { try FileManager.default.removeItem(at: root) }
            catch { Issue.record(error) }
            defaults.removePersistentDomain(forName: suite)
            throw error
        }
        defaults.set(true, forKey: "rememberFolderLayout")
        defaults.set(false, forKey: "alwaysOpenDualPane")
        defaults.set("details", forKey: "defaultViewMode")
        defaults.set("none", forKey: "defaultIconGrouping")
        defaults.set("year", forKey: "defaultGroupDateUnit")
        defaults.set("name", forKey: "defaultSortField")
        defaults.set(true, forKey: "defaultSortAscending")
        defaults.set([source.path: NavigationFolderLayout.source.stored,
                      destination.path: NavigationFolderLayout.destination.stored,
                      alternate.path: NavigationFolderLayout.alternate.stored], forKey: "folderLayouts")
        let keys = [
            "tabs", "favorites", "recent", "recentFolders", "tagNames", "tagColors",
            "home.widgets.hidden", "home.widgets.order", "sidebar.sections.hidden", "sidebar.sections.order",
            "adaptiveLayout", "adaptiveFolderLayouts", "showPreviewPane", "compactRows", "explorerIconSize",
            "hideExtensions", "fileCommandOrder", "hiddenFileCommandIDs", "hiddenFileCommands"
        ]
        let preferences = keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        for key in ["favorites", "recent", "recentFolders", "tagNames", "home.widgets.order", "sidebar.sections.order"] {
            UserDefaults.standard.set([String](), forKey: key)
        }
        UserDefaults.standard.set([String: Int](), forKey: "tagColors")
        UserDefaults.standard.set(false, forKey: "adaptiveLayout")
        UserDefaults.standard.set([String: Bool](), forKey: "adaptiveFolderLayouts")
        UserDefaults.standard.set(false, forKey: "showPreviewPane")
        UserDefaults.standard.set(false, forKey: "compactRows")
        UserDefaults.standard.set(48, forKey: "explorerIconSize")
        UserDefaults.standard.set(false, forKey: "hideExtensions")
        UserDefaults.standard.set(["Cloud Drives", "Locations", "Devices and Drives", "Recent Files"], forKey: "home.widgets.hidden")
        UserDefaults.standard.set(["Useful Locations", "Cloud Drives", "Locations", "Tags"], forKey: "sidebar.sections.hidden")
        let previousDelegate = NSApplication.shared.delegate
        let delegate = ExplorerApp()
        NSApp.delegate = delegate
        var saved: SavedTab?
        if restoring {
            let layout = NavigationFolderLayout.session
            var options = Self.filteredOptions
            options.sort = layout.sort
            options.ascending = layout.ascending
            saved = SavedTab(path: source.path, options: options, icons: true, viewMode: layout.view.rawValue,
                             iconGrouping: layout.grouping.rawValue, iconSize: layout.size,
                             groupDirection: layout.direction.rawValue, groupDateUnit: layout.dateUnit.rawValue)
        }
        let controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, gitReader: { _ in nil }, standardLocations: { [] })
        // Breadcrumb reads use the existing seam; listing reads target only the fixture directories.
        controller.address.readFolders = { _, _ in [] }
        delegate.controllers = [controller]
        self.suite = suite
        self.defaults = defaults
        self.root = root
        self.source = source
        self.destination = destination
        self.alternate = alternate
        self.previousDelegate = previousDelegate
        self.preferences = preferences
        self.delegate = delegate
        self.controller = controller
    }

    func captureListing() throws -> Task<Void, Never> {
        let task = try #require(controller.listingTask)
        tasks.append(task)
        return task
    }

    func finishListing() async throws {
        let task = try captureListing()
        await task.value
        let ancillary = Array(controller.address.folderTasks.values) + [controller.gitTask].compactMap { $0 }
        tasks.append(contentsOf: ancillary)
        for task in ancillary { await task.value }
        try Task.checkCancellation()
    }

    func prepareSource() async throws {
        controller.navigate(source)
        try await finishListing()
        controller.options = Self.filteredOptions
        controller.search.searchField.stringValue = controller.options.query
        controller.refresh(nil)
        try await finishListing()
        controller.browser.select(urls: [source.appendingPathComponent("keep-0.txt")])
        try #require(controller.browser.selected.count == 1)
        #expect(NavigationFolderLayout(browser: controller.browser, options: controller.options) == .source)
    }

    func cleanup() async {
        NSApp.delegate = delegate
        tasks += [controller.listingTask, controller.gitTask, controller.companion?.gitTask, controller.companion?.task].compactMap { $0 }
        tasks += Array(controller.address.folderTasks.values)
        if let companion = controller.companion { tasks += Array(companion.address.folderTasks.values) }
        for task in tasks { task.cancel() }
        controller.browser.selectionChanged = nil
        controller.address.cancelPendingWork()
        controller.companion?.stop()
        controller.showHome()
        controller.headerTabs.stopTracking()
        if let window = controller.window {
            for sheet in window.sheets { window.endSheet(sheet) }
        }
        controller.window?.delegate = nil
        controller.close()
        for task in tasks { await task.value }
        delegate.controllers = []
        do { try FileManager.default.removeItem(at: root) }
        catch { Issue.record(error) }
        NSApp.delegate = previousDelegate
        for (key, value) in preferences { UserDefaults.standard.set(value, forKey: key) }
        defaults.removePersistentDomain(forName: suite)
        withExtendedLifetime(delegate) {}
    }
}

@MainActor
private func withFolderNavigationLayoutFixture(destinationExists: Bool = true, destinationCount: Int = 2, restoring: Bool = false,
                                               _ body: @MainActor (FolderNavigationLayoutFixture) async throws -> Void) async throws {
    let fixture = try FolderNavigationLayoutFixture(destinationExists: destinationExists, destinationCount: destinationCount, restoring: restoring)
    do { try await body(fixture) }
    catch { await fixture.cleanup(); throw error }
    await fixture.cleanup()
}

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct FolderNavigationLayoutTests {
    @Test func absentDestinationRetainsSourceLayoutFiltersSelectionAndSavedTab() async throws {
        try await withFolderNavigationLayoutFixture(destinationExists: false) { fixture in
            try await fixture.prepareSource()
            let controller = fixture.controller
            let before = try NavigationWindowState(controller)
            controller.navigate(fixture.destination)
            #expect(try NavigationWindowState(controller) == before)
            try await fixture.finishListing()
            #expect(try NavigationWindowState(controller) == before)
            #expect(controller.browser.status.stringValue.contains("Cannot open"))
        }
    }

    @Test func cancellationBeforeAcceptanceRetainsSourceState() async throws {
        try await withFolderNavigationLayoutFixture { fixture in
            try await fixture.prepareSource()
            let controller = fixture.controller
            let before = try NavigationWindowState(controller)
            controller.navigate(fixture.destination)
            let cancelled = try fixture.captureListing()
            cancelled.cancel()
            #expect(try NavigationWindowState(controller) == before)
            await cancelled.value
            #expect(try NavigationWindowState(controller) == before)
        }
    }

    @Test(arguments: [false, true])
    func supersessionBeforeAcceptanceDiscardsTheProspectiveLayout(_ refreshSource: Bool) async throws {
        try await withFolderNavigationLayoutFixture { fixture in
            try await fixture.prepareSource()
            let controller = fixture.controller
            let before = try NavigationWindowState(controller)
            controller.navigate(fixture.destination)
            let superseded = try fixture.captureListing()
            if refreshSource { controller.refresh(nil) }
            else { controller.navigate(fixture.alternate) }
            #expect(try NavigationWindowState(controller) == before)
            try await fixture.finishListing()
            await superseded.value
            if refreshSource {
                #expect(try NavigationWindowState(controller) == before)
            } else {
                #expect(controller.history.current == fixture.alternate)
                #expect(NavigationFolderLayout(browser: controller.browser, options: controller.options) == .alternate)
                #expect(controller.browser.entries.map(\.name) == ["other.txt"])
                #expect(controller.options.query.isEmpty)
                #expect(controller.options.tag == nil)
            }
        }
    }

    @Test func firstDestinationDisplayUsesItsSavedLayoutAndSort() async throws {
        try await withFolderNavigationLayoutFixture { fixture in
            try await fixture.prepareSource()
            let controller = fixture.controller
            let before = try NavigationWindowState(controller)
            let selectionChanged = controller.browser.selectionChanged
            var firstLayout: NavigationFolderLayout?
            var firstOptions: BrowseOptions?
            var firstNames: [String] = []
            controller.browser.selectionChanged = { selected in
                selectionChanged?(selected)
                guard firstLayout == nil, controller.browser.entries.first?.url.deletingLastPathComponent() == fixture.destination else { return }
                firstLayout = NavigationFolderLayout(browser: controller.browser, options: controller.options)
                firstOptions = controller.options
                firstNames = controller.browser.entries.map(\.name)
            }
            defer { controller.browser.selectionChanged = selectionChanged }
            var proposedHistory = controller.history
            proposedHistory.visit(fixture.destination)
            controller.navigate(fixture.destination, proposedHistory: proposedHistory)
            #expect(try NavigationWindowState(controller) == before)
            try await fixture.finishListing()
            #expect(firstLayout == .destination)
            #expect(firstNames == ["item-1.txt", "item-0.txt"])
            var requested = FolderNavigationLayoutFixture.filteredOptions
            requested.sort = .size
            requested.ascending = false
            requested.query = ""
            requested.recursive = false
            requested.kind = .all
            requested.modifiedWithinDays = nil
            requested.tag = nil
            #expect(firstOptions == requested)
            #expect(controller.options == requested)
            #expect(controller.history == proposedHistory)
            #expect(controller.address.current == fixture.destination)
            #expect(controller.search.searchField.stringValue.isEmpty)
            #expect(controller.browser.selected.isEmpty)
            #expect(controller.saved.path == fixture.destination.path)
            #expect(controller.saved.groupDateUnit == "day")
            let picker = try NavigationPickerState(controller)
            #expect(picker.view == "list")
            #expect(picker.grouping == "dateModified")
            #expect(picker.direction == 1)
            #expect(picker.dateUnit == "day")
            #expect(picker.size == 96)
            #expect(picker.hidden)
        }
    }

    @Test func explicitRefreshKeepsLiveLayoutAndFiltersDespiteDifferentSavedPreferences() async throws {
        try await withFolderNavigationLayoutFixture { fixture in
            try await fixture.prepareSource()
            let controller = fixture.controller
            let before = try NavigationWindowState(controller)
            var layouts = try #require(fixture.defaults.dictionary(forKey: "folderLayouts"))
            layouts[fixture.source.path] = NavigationFolderLayout.destination.stored
            fixture.defaults.set(layouts, forKey: "folderLayouts")
            controller.refresh(nil)
            #expect(try NavigationWindowState(controller) == before)
            try await fixture.finishListing()
            #expect(try NavigationWindowState(controller) == before)
        }
    }

    @Test func initialSavedTabRestorationTakesPrecedenceOverRememberedFolderLayout() async throws {
        try await withFolderNavigationLayoutFixture(restoring: true) { fixture in
            let controller = fixture.controller
            #expect(NavigationFolderLayout(browser: controller.browser, options: controller.options) == .session)
            #expect(controller.saved.path == fixture.source.path)
            try await fixture.finishListing()
            #expect(NavigationFolderLayout(browser: controller.browser, options: controller.options) == .session)
            var requested = FolderNavigationLayoutFixture.filteredOptions
            requested.sort = .created
            requested.ascending = false
            #expect(controller.options == requested)
            #expect(controller.search.searchField.stringValue == "keep")
            #expect(controller.browser.entries.count == 2)
            #expect(controller.history.current == fixture.source)
            #expect(controller.saved.groupDateUnit == "day")
        }
    }

    @Test(arguments: [false, true])
    func firstPartialSnapshotCommitsOnceAndSurvivesLaterCancellation(_ cancelAfterPartial: Bool) async throws {
        try await withFolderNavigationLayoutFixture(destinationCount: 251) { fixture in
            try await fixture.prepareSource()
            let controller = fixture.controller
            let selectionChanged = controller.browser.selectionChanged
            var partialLayout: NavigationFolderLayout?
            var partialOptions: BrowseOptions?
            var partialEntries: [FileEntry] = []
            var displayCounts: Set<Int> = []
            controller.browser.selectionChanged = { selected in
                selectionChanged?(selected)
                guard controller.browser.entries.first?.url.deletingLastPathComponent() == fixture.destination else { return }
                displayCounts.insert(controller.browser.entries.count)
                guard controller.browser.entries.count == 250, partialLayout == nil else { return }
                partialLayout = NavigationFolderLayout(browser: controller.browser, options: controller.options)
                partialOptions = controller.options
                partialEntries = controller.browser.entries
                #expect(controller.history.current == fixture.destination)
                #expect(controller.saved.path == fixture.destination.path)
                if cancelAfterPartial {
                    controller.listingTask?.cancel()
                } else {
                    // These existing picker actions must survive the request's final snapshot.
                    let picker = controller.makeLayoutPicker()
                    picker.choose?("tiles")
                    picker.resize?(64)
                    picker.group?(.dateCreated)
                    picker.groupDirectionChanged?(.ascending)
                    picker.groupDateUnitChanged?(.month)
                }
            }
            defer { controller.browser.selectionChanged = selectionChanged }
            controller.navigate(fixture.destination)
            try await fixture.finishListing()
            #expect(partialLayout == .destination)
            #expect(partialOptions?.sort == .size)
            #expect(partialOptions?.ascending == false)
            #expect(partialOptions?.query == "")
            #expect(partialOptions?.tag == nil)
            #expect(controller.history.current == fixture.destination)
            #expect(controller.saved.path == fixture.destination.path)
            #expect(partialEntries.map(\.size) == partialEntries.map(\.size).sorted(by: >))
            if cancelAfterPartial {
                #expect(displayCounts == [250])
                #expect(controller.browser.entries == partialEntries)
                #expect(NavigationFolderLayout(browser: controller.browser, options: controller.options) == .destination)
                #expect(controller.saved.iconSize == 96)
            } else {
                #expect(displayCounts == [250, 251])
                let edited = NavigationFolderLayout(view: .tiles, grouping: .dateCreated, direction: .ascending,
                                                    dateUnit: .month, size: 64, sort: .size, ascending: false)
                #expect(NavigationFolderLayout(browser: controller.browser, options: controller.options) == edited)
                #expect(controller.browser.entries.map(\.size) == (1...251).reversed().map { Int64($0) })
                #expect(controller.saved.iconSize == 64)
            }
        }
    }

    @Test func primaryNavigationLeavesTheActiveCompanionAndItsPickerIndependent() async throws {
        try await withFolderNavigationLayoutFixture { fixture in
            try await fixture.prepareSource()
            let controller = fixture.controller
            controller.openCompanion(fixture.alternate)
            let pane = try #require(controller.companion)
            pane.address.readFolders = { _, _ in [] }
            let task = try #require(pane.task)
            await task.value
            pane.browser.select(urls: [fixture.alternate.appendingPathComponent("other.txt")])
            controller.secondaryIsActive = true
            let layout = NavigationFolderLayout(browser: pane.browser, options: pane.options)
            let options = pane.options
            let entries = pane.browser.entries
            let selection = pane.browser.selected.map(\.url)
            let picker = try NavigationPickerState(controller)
            controller.navigate(fixture.destination)
            #expect(try NavigationPickerState(controller) == picker)
            try await fixture.finishListing()
            #expect(controller.history.current == fixture.destination)
            #expect(NavigationFolderLayout(browser: controller.browser, options: controller.options) == .destination)
            #expect(pane.location == fixture.alternate)
            #expect(NavigationFolderLayout(browser: pane.browser, options: pane.options) == layout)
            #expect(pane.options == options)
            #expect(pane.browser.entries == entries)
            #expect(pane.browser.selected.map(\.url) == selection)
            #expect(try NavigationPickerState(controller) == picker)
        }
    }
}
}
