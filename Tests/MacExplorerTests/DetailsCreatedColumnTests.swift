import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

private struct CreatedColumnPaneState: Equatable {
    let view: FileBrowser.ViewMode
    let grouping: FileGrouping
    let direction: FileGroupDirection
    let dateUnit: FileGroupDateUnit
    let iconSize: CGFloat
    let options: BrowseOptions
    let entries: [FileEntry]
    let selection: [URL]
    let rows: IndexSet
    let columns: [String]

    @MainActor init(_ browser: FileBrowser, options: BrowseOptions) {
        view = browser.viewMode
        grouping = browser.iconGrouping
        direction = browser.groupDirection
        dateUnit = browser.groupDateUnit
        iconSize = browser.iconSize
        self.options = options
        entries = browser.entries
        selection = browser.selected.map(\.url)
        rows = browser.table.selectedRowIndexes
        columns = browser.table.tableColumns.map(\.identifier.rawValue)
    }
}

@MainActor
private final class CreatedColumnFixture {
    let root: URL
    let defaults: UserDefaults
    let application: ExplorerApp
    private let suite: String
    private let previousDelegate: (any NSApplicationDelegate)?
    private let previousAppearance: NSAppearance?
    private let windowAppearances: [(NSWindow, NSAppearance?)]
    private let preferences: [(String, Any?)]
    private var settingsWindows: [ExplorerSettings] = []
    private var tasks: [Task<Void, Never>] = []
    var changedKeys: [String] = []

    init() throws {
        suite = "DetailsCreatedColumn-\(UUID().uuidString)"
        defaults = try #require(UserDefaults(suiteName: suite))
        root = try AppKitWindowTests.temporaryRoot(suite)
        let isolated: [String: Any] = [
            "tabs": Data(), "favorites": [String](), "recent": [String](), "recentFolders": [String](),
            "tagNames": [String](), "tagColors": [String: Int](),
            "home.widgets.hidden": ["Cloud Drives", "Locations", "Devices and Drives", "Recent Files"],
            "home.widgets.order": [String](), "sidebar.sections.hidden": ["Useful Locations", "Cloud Drives", "Locations", "Tags"],
            "sidebar.sections.order": [String](), "adaptiveLayout": false, "adaptiveFolderLayouts": [String: Bool](),
            "rememberFolderLayout": false, "folderLayouts": [String: [String: Any]](), "folderBackgrounds": [String: Data](),
            "explorerTheme": "light", "explorerIconSize": 48, "explorerTextSize": 13, "compactRows": false,
            "defaultViewMode": "details", "defaultIconGrouping": "none", "defaultGroupDateUnit": "year",
            "defaultSortField": "name", "defaultSortAscending": true, "showHiddenFiles": false, "foldersFirst": true,
            "showPreviewPane": false, "showSidebar": true, "showDetailsPane": false, "alwaysOpenDualPane": false,
            "hideExtensions": false, "fileCommandOrder": [String](), "hiddenFileCommandIDs": [String](),
            "hiddenFileCommands": [String](), "fileCommandPresentation": [String: [String: Bool]]()
        ]
        let nativeApplication = NSApplication.shared
        previousDelegate = nativeApplication.delegate
        previousAppearance = nativeApplication.appearance
        windowAppearances = nativeApplication.windows.map { ($0, $0.appearance) }
        let columnKeys = ["name", "modified", "created", "kind", "size", "tags", "git", "gitAuthorDetails", "gitDateDetails", "gitMessageDetails", "gitSHADetails"].map { "column.\($0)" }
        preferences = (Array(isolated.keys) + columnKeys).map { ($0, UserDefaults.standard.object(forKey: $0)) }
        for key in columnKeys { UserDefaults.standard.removeObject(forKey: key) }
        for (key, value) in isolated {
            UserDefaults.standard.set(value, forKey: key)
            defaults.set(value, forKey: key)
        }
        application = ExplorerApp(operations: FileOperations(journal: root.appendingPathComponent("operations.json")))
        nativeApplication.delegate = application
    }

    func window(saved: SavedTab? = nil) -> ExplorerWindow {
        let controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, standardLocations: { [] })
        controller.address.readFolders = { _, _ in [] }
        controller.gitReader = { _ in nil }
        controller.window?.isReleasedWhenClosed = false
        application.controllers.append(controller)
        return controller
    }

    func settings() throws -> ExplorerSettings {
        let settings = ExplorerSettings(defaults: defaults, terminalApps: [], currentFolder: { nil }) { [weak self] values, key in
            self?.changedKeys.append(key)
            self?.application.applySettings(values, changedKey: key)
        }
        settingsWindows.append(settings)
        let content = try #require(settings.window?.contentView)
        let tabs = try #require(content.subviews.compactMap { $0 as? NSTabView }.first)
        tabs.selectTabViewItem(withIdentifier: "Layout")
        return settings
    }

    func entries(in folder: URL) throws -> [FileEntry] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        return try [0, 1].map { index in
            let file = folder.appendingPathComponent("File\(index).txt")
            try Data([65]).write(to: file)
            let created = Date(timeIntervalSince1970: 1_262_304_000 + Double(index) * 31_536_000)
            let modified = Date(timeIntervalSince1970: 1_577_836_800 - Double(index) * 31_536_000)
            try FileManager.default.setAttributes([.creationDate: created, .modificationDate: modified], ofItemAtPath: file.path)
            let entry = try FileEntry(url: file)
            try #require(entry.created == created)
            try #require(entry.modified == modified)
            return entry
        }
    }

    func settle() async {
        let listings = application.controllers.flatMap { [$0.listingTask, $0.companion?.task].compactMap { $0 } }
        tasks += listings
        for task in listings { await task.value }
        let ancillary = application.controllers.flatMap { controller in
            [controller.gitTask].compactMap { $0 } + Array(controller.address.folderTasks.values)
                + (controller.companion.map { Array($0.address.folderTasks.values) } ?? [])
        }
        tasks += ancillary
        for task in ancillary { await task.value }
    }

    func cleanup() async {
        for settings in settingsWindows { settings.close() }
        for controller in application.controllers {
            tasks += [controller.listingTask, controller.gitTask, controller.companion?.task].compactMap { $0 }
            tasks += Array(controller.address.folderTasks.values)
            if let pane = controller.companion { tasks += Array(pane.address.folderTasks.values) }
            controller.address.cancelPendingWork()
            controller.sidebar.cancelPendingNavigation()
            controller.companion?.stop()
            controller.browser.suspendFolderSurface()
            controller.companion?.browser.suspendFolderSurface()
            controller.showHome()
            controller.headerTabs.stopTracking()
            controller.window?.delegate = nil
            controller.close()
        }
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
        application.controllers = []
        do { try FileManager.default.removeItem(at: root) }
        catch { Issue.record(error) }
        NSApp.appearance = previousAppearance
        for (window, appearance) in windowAppearances { window.appearance = appearance }
        for (key, value) in preferences { UserDefaults.standard.set(value, forKey: key) }
        defaults.removePersistentDomain(forName: suite)
        NSApp.delegate = previousDelegate
        withExtendedLifetime(application) {}
    }
}

@MainActor
private func withCreatedColumnFixture(_ body: @MainActor (CreatedColumnFixture) async throws -> Void) async throws {
    let fixture = try CreatedColumnFixture()
    do { try await body(fixture) }
    catch {
        await fixture.cleanup()
        throw error
    }
    await fixture.cleanup()
}

@MainActor
private func createdColumnToggle(in view: NSView) -> NSButton? {
    if let button = view as? NSButton, button.title == "Date Created" { return button }
    for child in view.subviews {
        if let button = createdColumnToggle(in: child) { return button }
    }
    return nil
}

extension AppKitWindowTests {
@Suite @MainActor
struct DetailsCreatedColumnTests {
    @Test func createdCellUsesBirthDateAndHeadersDispatchDistinctSortFields() async throws {
        try await withCreatedColumnFixture { fixture in
            let entries = try fixture.entries(in: fixture.root.appendingPathComponent("Dates"))
            let browser = FileBrowser()
            browser.home.standardLocations = { [] }
            browser.loadViewIfNeeded()
            defer { browser.suspendFolderSurface() }
            browser.display(entries)
            let created = try #require(browser.table.tableColumn(withIdentifier: .init("created")))
            let modified = try #require(browser.table.tableColumn(withIdentifier: .init("modified")))
            #expect(created.title == "Date Created")
            #expect(created.headerCell.stringValue == "Date Created")
            #expect(created.isHidden)
            #expect(!modified.isHidden)
            #expect(browser.table.allowsColumnReordering)
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            formatter.doesRelativeDateFormatting = true
            for row in entries.indices {
                let createdCell = try #require(browser.tableView(browser.table, viewFor: created, row: row) as? NSTableCellView)
                let modifiedCell = try #require(browser.tableView(browser.table, viewFor: modified, row: row) as? NSTableCellView)
                #expect(createdCell.textField?.stringValue == formatter.string(from: entries[row].created))
                #expect(modifiedCell.textField?.stringValue == formatter.string(from: entries[row].modified))
                #expect(createdCell.textField?.stringValue != modifiedCell.textField?.stringValue)
                #expect(createdCell.textField?.accessibilityLabel() == "Date Created")
                #expect(createdCell.toolTip == formatter.string(from: entries[row].created))
            }
            var dispatched: [(SortField, Bool)] = []
            browser.sortChanged = { dispatched.append(($0, $1)) }
            for column in [created, modified] {
                let prototype = try #require(column.sortDescriptorPrototype)
                #expect(prototype.key == column.identifier.rawValue)
                browser.table.sortDescriptors = [prototype]
                browser.table.sortDescriptors = [try #require(prototype.reversedSortDescriptor as? NSSortDescriptor)]
            }
            #expect(dispatched.map { $0.0 } == [.created, .created, .modified, .modified])
            #expect(dispatched.map { $0.1 } == [true, false, true, false])
            var options = BrowseOptions()
            options.sort = .created
            #expect(options.arrange(entries).map(\.name) == ["File0.txt", "File1.txt"])
            options.sort = .modified
            #expect(options.arrange(entries).map(\.name) == ["File1.txt", "File0.txt"])
        }
    }

    @Test func settingsDefaultOffPersistAndApplyToRestoredWindow() async throws {
        try await withCreatedColumnFixture { fixture in
            let controller = fixture.window()
            fixture.defaults.set(false, forKey: "column.modified")
            fixture.defaults.set(false, forKey: "column.size")
            fixture.defaults.set(false, forKey: "column.name")
            let settings = try fixture.settings()
            let content = try #require(settings.window?.contentView)
            let toggle = try #require(createdColumnToggle(in: content))
            #expect(toggle.state == .off)
            #expect(fixture.defaults.object(forKey: "column.created") == nil)
            #expect(toggle.isEnabled)
            #expect(toggle.focusRingType != .none)
            toggle.state = .on
            NSApp.sendAction(try #require(toggle.action), to: toggle.target, from: toggle)
            #expect(fixture.changedKeys == ["column.created"])
            #expect(fixture.defaults.object(forKey: "column.created") as? Bool == true)
            #expect(controller.browser.table.tableColumn(withIdentifier: .init("created"))?.isHidden == false)
            controller.browser.viewMode = .icons
            controller.options.sort = .tags
            let restored = fixture.window(saved: controller.saved)
            #expect(restored.browser.viewMode == .icons)
            #expect(restored.options.sort == .tags)
            #expect(restored.browser.table.tableColumn(withIdentifier: .init("created"))?.isHidden == false)
            #expect(restored.browser.table.tableColumn(withIdentifier: .init("modified"))?.isHidden == true)
            #expect(restored.browser.table.tableColumn(withIdentifier: .init("size"))?.isHidden == true)
            #expect(restored.browser.table.tableColumn(withIdentifier: .init("name"))?.isHidden == false)
            let reopened = try fixture.settings()
            let reopenedContent = try #require(reopened.window?.contentView)
            let persistedToggle = try #require(createdColumnToggle(in: reopenedContent))
            #expect(persistedToggle.state == .on)
            persistedToggle.state = .off
            NSApp.sendAction(try #require(persistedToggle.action), to: persistedToggle.target, from: persistedToggle)
            #expect(fixture.defaults.object(forKey: "column.created") as? Bool == false)
            #expect(fixture.defaults.object(forKey: "column.modified") as? Bool == false)
            #expect(fixture.defaults.object(forKey: "column.size") as? Bool == false)
            #expect(controller.browser.table.tableColumn(withIdentifier: .init("created"))?.isHidden == true)
            #expect(restored.browser.table.tableColumn(withIdentifier: .init("created"))?.isHidden == true)
        }
    }

    @Test func visibilityUpdatesBothPanesInEveryWindowWithoutReloadingOrRestoringLayouts() async throws {
        try await withCreatedColumnFixture { fixture in
            var controllers: [ExplorerWindow] = []
            for index in 0..<2 {
                let primary = fixture.root.appendingPathComponent("Primary\(index)")
                let secondary = fixture.root.appendingPathComponent("Secondary\(index)")
                let primaryEntries = try fixture.entries(in: primary)
                let secondaryEntries = try fixture.entries(in: secondary)
                let controller = fixture.window()
                controller.navigate(primary)
                controller.openCompanion(secondary)
                controller.companion?.address.readFolders = { _, _ in [] }
                await fixture.settle()
                let pane = try #require(controller.companion)
                controller.browser.viewMode = .details
                controller.browser.iconGrouping = .dateCreated
                controller.browser.groupDirection = .descending
                controller.browser.groupDateUnit = .month
                controller.browser.iconSize = 112
                controller.options.sort = .modified
                controller.options.ascending = false
                pane.browser.viewMode = .icons
                pane.browser.iconGrouping = .size
                pane.browser.groupDirection = .ascending
                pane.browser.groupDateUnit = .day
                pane.browser.iconSize = 32
                pane.options.sort = .created
                pane.options.ascending = true
                controller.browser.select(urls: [primaryEntries[1].url])
                pane.browser.select(urls: [secondaryEntries[0].url])
                let createdIndex = try #require(controller.browser.table.tableColumns.firstIndex { $0.identifier.rawValue == "created" })
                controller.browser.table.moveColumn(createdIndex, toColumn: controller.browser.table.tableColumns.count - 1)
                controller.secondaryIsActive = true
                #expect(controller.browser.selected.count == 1)
                #expect(pane.browser.selected.count == 1)
                controllers.append(controller)
            }
            let snapshots = try controllers.map { controller in
                let pane = try #require(controller.companion)
                return (CreatedColumnPaneState(controller.browser, options: controller.options),
                        CreatedColumnPaneState(pane.browser, options: pane.options), controller.history, pane.history)
            }
            var displayChanges = 0
            for controller in controllers {
                controller.browser.selectionChanged = { _ in displayChanges += 1 }
                controller.companion?.browser.selectionChanged = { _ in displayChanges += 1 }
            }
            let settings = try fixture.settings()
            let content = try #require(settings.window?.contentView)
            let toggle = try #require(createdColumnToggle(in: content))
            for enabled in [true, false] {
                toggle.state = enabled ? .on : .off
                NSApp.sendAction(try #require(toggle.action), to: toggle.target, from: toggle)
                await fixture.settle()
                for (index, controller) in controllers.enumerated() {
                    let pane = try #require(controller.companion)
                    #expect(CreatedColumnPaneState(controller.browser, options: controller.options) == snapshots[index].0)
                    #expect(CreatedColumnPaneState(pane.browser, options: pane.options) == snapshots[index].1)
                    #expect(controller.history == snapshots[index].2)
                    #expect(pane.history == snapshots[index].3)
                    #expect(controller.secondaryIsActive)
                    for browser in [controller.browser, pane.browser] {
                        #expect(browser.table.tableColumn(withIdentifier: .init("created"))?.isHidden == !enabled)
                    }
                }
                #expect(displayChanges == 0)
            }
        }
    }

    @Test(arguments: [FileBrowser.ViewMode.gallery, .list, .columns])
    func visibilityEditsSurviveReturningToDetails(_ mode: FileBrowser.ViewMode) async throws {
        try await withCreatedColumnFixture { fixture in
            let controller = fixture.window()
            let column = try #require(controller.browser.table.tableColumn(withIdentifier: .init("created")))
            let settings = try fixture.settings()
            let content = try #require(settings.window?.contentView)
            let toggle = try #require(createdColumnToggle(in: content))
            for enabled in [true, false] {
                controller.browser.viewMode = mode
                toggle.state = enabled ? .on : .off
                NSApp.sendAction(try #require(toggle.action), to: toggle.target, from: toggle)
                #expect(column.isHidden)
                #expect(controller.browser.viewMode == mode)
                controller.browser.viewMode = .details
                #expect(column.isHidden == !enabled)
                #expect(controller.browser.table.tableColumn(withIdentifier: .init("name"))?.isHidden == false)
            }
            UserDefaults.standard.set(true, forKey: "column.created")
            let companion = CompanionPane(standardLocations: { [] })
            companion.loadViewIfNeeded()
            #expect(companion.browser.table.tableColumn(withIdentifier: .init("created"))?.isHidden == false)
            companion.stop()
        }
    }
}
}
