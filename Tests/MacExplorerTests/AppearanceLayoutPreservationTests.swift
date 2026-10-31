import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

private struct AppearancePaneState: Equatable {
    var view: FileBrowser.ViewMode
    var grouping: FileGrouping
    var direction: FileGroupDirection
    var dateUnit: FileGroupDateUnit
    var iconSize: CGFloat
    var options: BrowseOptions
    var entries: [FileEntry]
    let selection: [URL]

    @MainActor init(_ browser: FileBrowser, options: BrowseOptions) {
        view = browser.viewMode
        grouping = browser.iconGrouping
        direction = browser.groupDirection
        dateUnit = browser.groupDateUnit
        iconSize = browser.iconSize
        self.options = options
        entries = browser.entries
        selection = browser.selected.map(\.url)
    }
}

@MainActor
private final class AppearanceLayoutFixture {
    let root: URL
    let primary: URL
    let secondary: URL
    let defaults: UserDefaults
    let application: ExplorerApp
    private let suite: String
    private let previousDelegate: (any NSApplicationDelegate)?
    private let previousAppearance: NSAppearance?
    private let windowAppearances: [(NSWindow, NSAppearance?)]
    private let preferences: [(String, Any?)]
    private var tasks: [Task<Void, Never>] = []

    init() throws {
        let suite = "AppearanceLayout-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let root = try AppKitWindowTests.temporaryRoot(suite)
        let primary = root.appendingPathComponent("Primary", isDirectory: true)
        let secondary = root.appendingPathComponent("Secondary", isDirectory: true)
        do {
            for folder in [primary, secondary] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                try FileManager.default.createDirectory(at: folder.appendingPathComponent("Selected", isDirectory: true), withIntermediateDirectories: false)
                try Data([65]).write(to: folder.appendingPathComponent("small.txt"))
                try Data(repeating: 66, count: 20).write(to: folder.appendingPathComponent("large.txt"))
            }
        } catch {
            do { try FileManager.default.removeItem(at: root) }
            catch { Issue.record(error) }
            defaults.removePersistentDomain(forName: suite)
            throw error
        }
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
        preferences = isolated.keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
        for (key, value) in isolated {
            UserDefaults.standard.set(value, forKey: key)
            defaults.set(value, forKey: key)
        }
        application = ExplorerApp()
        self.root = root
        self.primary = primary
        self.secondary = secondary
        self.defaults = defaults
        self.suite = suite
        nativeApplication.delegate = application
    }

    func window(saved: SavedTab? = nil) -> ExplorerWindow {
        // Both Home and sidebar receive empty standard locations before their views are built.
        let controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, gitReader: { _ in nil }, standardLocations: { [] })
        controller.address.readFolders = { _, _ in [] }
        controller.companion?.address.readFolders = { _, _ in [] }
        controller.companion?.browser.home.standardLocations = { [] }
        controller.window?.isReleasedWhenClosed = false
        application.controllers.append(controller)
        return controller
    }

    func distinctPanes() async throws -> ExplorerWindow {
        let controller = window()
        controller.navigate(primary)
        await settle()
        let pane = CompanionPane()
        pane.browser.home.standardLocations = { [] }
        pane.address.readFolders = { _, _ in [] }
        let item = NSSplitViewItem(viewController: pane)
        controller.paneSplit.addSplitViewItem(item)
        controller.companion = pane
        pane.navigate(secondary)
        await settle()
        controller.browser.viewMode = .tiles
        controller.browser.iconGrouping = .size
        controller.browser.groupDirection = .descending
        controller.browser.groupDateUnit = .month
        controller.browser.iconSize = 112
        controller.options.sort = .size
        controller.options.ascending = false
        controller.options.foldersFirst = false
        pane.browser.viewMode = .list
        pane.browser.iconGrouping = .name
        pane.browser.groupDirection = .descending
        pane.browser.groupDateUnit = .day
        pane.browser.iconSize = 48
        pane.options.sort = .name
        pane.options.ascending = false
        controller.browser.display(controller.options.arrange(controller.browser.entries), directory: primary)
        pane.browser.display(pane.options.arrange(pane.browser.entries), directory: secondary)
        controller.browser.select(urls: [primary.appendingPathComponent("Selected", isDirectory: true)])
        pane.browser.select(urls: [secondary.appendingPathComponent("Selected", isDirectory: true)])
        controller.secondaryIsActive = true
        try #require(controller.browser.selected.count == 1)
        try #require(pane.browser.selected.count == 1)
        return controller
    }

    func change(_ key: String, to value: Any) {
        defaults.set(value, forKey: key)
        application.applySettings(ExplorerSettingsValues(defaults: defaults), changedKey: key)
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
        NSApp.delegate = application
        for controller in application.controllers {
            tasks += [controller.listingTask, controller.gitTask, controller.companion?.gitTask, controller.companion?.task].compactMap { $0 }
            tasks += Array(controller.address.folderTasks.values)
            if let pane = controller.companion { tasks += Array(pane.address.folderTasks.values) }
            controller.address.cancelPendingWork()
            controller.companion?.stop()
            controller.showHome()
            controller.headerTabs.stopTracking()
            for sheet in controller.window?.sheets ?? [] { controller.window?.endSheet(sheet) }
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
private func withAppearanceLayoutFixture(_ body: @MainActor (AppearanceLayoutFixture) async throws -> Void) async throws {
    let fixture = try AppearanceLayoutFixture()
    do {
        try #require(fixture.application.favorites.isEmpty)
        try #require(fixture.application.recent.isEmpty)
        try #require(fixture.application.recentFolders.isEmpty)
        try #require(fixture.application.cloudDrives.isEmpty)
        try #require(fixture.application.volumes.isEmpty)
        try await body(fixture)
    } catch {
        await fixture.cleanup()
        throw error
    }
    await fixture.cleanup()
}

extension AppKitWindowTests {
@Suite @MainActor
struct AppearanceLayoutPreservationTests {
    @Test(arguments: ["explorerTheme", "explorerTextSize", "compactRows", "startupFolder", "terminalApp",
                      "openFoldersInTabs", "switchToNewTab", "newTabPlacement", "alwaysOpenDualPane",
                      "showTabCloseButtons", "showTabActions", "confirmClosingMultipleTabs",
                      "showSidebar", "showDetailsPane", "showPreviewPane", "column.size", "folderBackgrounds"])
    func unrelatedChangesPreserveBothPaneLayoutsAndSelection(_ key: String) async throws {
        try await withAppearanceLayoutFixture { fixture in
            let controller = try await fixture.distinctPanes()
            let pane = try #require(controller.companion)
            let primary = AppearancePaneState(controller.browser, options: controller.options)
            let secondary = AppearancePaneState(pane.browser, options: pane.options)
            let history = controller.history
            let primaryHeight = controller.browser.table.rowHeight
            let secondaryHeight = pane.browser.table.rowHeight
            let encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            let saved = try encoder.encode(controller.saved)
            let primaryText = NSTextField(labelWithString: "Primary font")
            let secondaryText = NSTextField(labelWithString: "Companion font")
            controller.browser.view.addSubview(primaryText)
            pane.view.addSubview(secondaryText)
            var primaryDisplays = 0
            var secondaryDisplays = 0
            let primaryChanged = controller.browser.selectionChanged
            let secondaryChanged = pane.browser.selectionChanged
            controller.browser.selectionChanged = { entries in primaryDisplays += 1; primaryChanged?(entries) }
            pane.browser.selectionChanged = { entries in secondaryDisplays += 1; secondaryChanged?(entries) }
            defer {
                controller.browser.selectionChanged = primaryChanged
                pane.browser.selectionChanged = secondaryChanged
            }
            let values: [String: Any] = [
                "explorerTheme": "dark", "explorerTextSize": 18, "compactRows": true,
                "startupFolder": fixture.secondary.path, "terminalApp": "/Fixture/Terminal.app",
                "openFoldersInTabs": false, "switchToNewTab": false, "newTabPlacement": "afterCurrent",
                "alwaysOpenDualPane": true, "showTabCloseButtons": false, "showTabActions": false,
                "confirmClosingMultipleTabs": false, "showSidebar": false, "showDetailsPane": true,
                "showPreviewPane": true, "column.size": false, "folderBackgrounds": [String: Data]()
            ]
            fixture.change(key, to: try #require(values[key]))
            await fixture.settle()
            #expect(AppearancePaneState(controller.browser, options: controller.options) == primary)
            #expect(AppearancePaneState(pane.browser, options: pane.options) == secondary)
            #expect(controller.history == history)
            #expect(pane.location == fixture.secondary)
            #expect(controller.secondaryIsActive)
            #expect(try encoder.encode(controller.saved) == saved)
            #expect(primaryDisplays == 0)
            #expect(secondaryDisplays == 0)
            if key == "explorerTheme" {
                #expect(NSApp.appearance?.name == .darkAqua)
                #expect(controller.window?.appearance?.name == .darkAqua)
            }
            if key == "explorerTextSize" {
                #expect(primaryText.font?.pointSize == 18)
                #expect(secondaryText.font?.pointSize == 18)
                #expect(controller.browser.table.rowHeight == 30)
                #expect(pane.browser.table.rowHeight == 30)
            } else if key == "compactRows" {
                #expect(controller.browser.table.rowHeight == 23)
                #expect(pane.browser.table.rowHeight == 23)
            } else {
                #expect(controller.browser.table.rowHeight == primaryHeight)
                #expect(pane.browser.table.rowHeight == secondaryHeight)
            }
            if key == "explorerTextSize" || key == "compactRows" {
                let layout = try #require(pane.browser.collection.collectionViewLayout as? NSCollectionViewFlowLayout)
                #expect(layout.itemSize.height == pane.browser.table.rowHeight)
            }
            if key == "showPreviewPane" {
                let preview = try #require(controller.splits.splitViewItems.first { $0.viewController === controller.filePreview })
                #expect(!preview.isCollapsed)
                fixture.change(key, to: false)
                #expect(preview.isCollapsed)
                #expect(AppearancePaneState(controller.browser, options: controller.options) == primary)
                #expect(AppearancePaneState(pane.browser, options: pane.options) == secondary)
            }
            if key == "showSidebar" { #expect(controller.splits.splitViewItems.first?.isCollapsed == true) }
            if key == "showDetailsPane" { #expect(!controller.inspectorItem.isCollapsed) }
            if key == "column.size" { #expect(controller.browser.table.tableColumn(withIdentifier: .init("size"))?.isHidden == true) }
        }
    }

    @Test func explicitIconSizeReachesBothPanesInEveryWindowWithoutRestoringLayout() async throws {
        try await withAppearanceLayoutFixture { fixture in
            let first = try await fixture.distinctPanes()
            let second = try await fixture.distinctPanes()
            second.browser.iconSize = 80
            second.companion?.browser.iconSize = 32
            let before = try [first, second].map { controller in
                let pane = try #require(controller.companion)
                return (AppearancePaneState(controller.browser, options: controller.options),
                        AppearancePaneState(pane.browser, options: pane.options))
            }
            fixture.change("explorerIconSize", to: 72)
            await fixture.settle()
            for (index, controller) in [first, second].enumerated() {
                let pane = try #require(controller.companion)
                var expectedPrimary = before[index].0
                var expectedCompanion = before[index].1
                expectedPrimary.iconSize = 72
                expectedCompanion.iconSize = 72
                #expect(AppearancePaneState(controller.browser, options: controller.options) == expectedPrimary)
                #expect(AppearancePaneState(pane.browser, options: pane.options) == expectedCompanion)
                #expect(controller.saved.iconSize == 72)
                #expect(controller.saved.companionIconSize == 72)
                #expect(controller.secondaryIsActive)
            }
        }
    }

    @Test func initializationStillAppliesGlobalDefaults() async throws {
        try await withAppearanceLayoutFixture { fixture in
            fixture.defaults.set(80, forKey: "explorerIconSize")
            fixture.defaults.set("icons", forKey: "defaultViewMode")
            fixture.defaults.set("kind", forKey: "defaultIconGrouping")
            fixture.defaults.set("month", forKey: "defaultGroupDateUnit")
            fixture.defaults.set("modified", forKey: "defaultSortField")
            fixture.defaults.set(false, forKey: "defaultSortAscending")
            let controller = fixture.window()
            #expect(controller.browser.iconSize == 80)
            #expect(controller.browser.viewMode == .icons)
            #expect(controller.browser.iconGrouping == .kind)
            #expect(controller.browser.groupDateUnit == .month)
            #expect(controller.options.sort == .modified)
            #expect(!controller.options.ascending)
            let before = AppearancePaneState(controller.browser, options: controller.options)
            fixture.change("explorerTheme", to: "dark")
            #expect(AppearancePaneState(controller.browser, options: controller.options) == before)
            #expect(controller.listingTask == nil)
        }
    }

    @Test(arguments: ["defaultViewMode", "defaultIconGrouping", "defaultGroupDateUnit", "defaultSortField",
                      "defaultSortAscending", "foldersFirst", "showHiddenFiles"])
    func explicitLayoutChangesApplyOnlyTheirFields(_ key: String) async throws {
        try await withAppearanceLayoutFixture { fixture in
            let controller = try await fixture.distinctPanes()
            let pane = try #require(controller.companion)
            var primary = AppearancePaneState(controller.browser, options: controller.options)
            var secondary = AppearancePaneState(pane.browser, options: pane.options)
            let value: Any
            switch key {
            case "defaultViewMode": value = "icons"; primary.view = .icons
            case "defaultIconGrouping": value = "dateCreated"; primary.grouping = .dateCreated; primary.direction = .ascending
            case "defaultGroupDateUnit": value = "day"; primary.dateUnit = .day; secondary.dateUnit = .day
            case "defaultSortField": value = "modified"; primary.options.sort = .modified
            case "defaultSortAscending": value = true; primary.options.ascending = true
            case "foldersFirst": value = true; primary.options.foldersFirst = true
            case "showHiddenFiles": value = true; primary.options.showHidden = true
            default: Issue.record("Unexpected layout key: \(key)"); return
            }
            primary.entries = primary.options.arrange(primary.entries)
            fixture.change(key, to: value)
            await fixture.settle()
            #expect(AppearancePaneState(controller.browser, options: controller.options) == primary)
            #expect(AppearancePaneState(pane.browser, options: pane.options) == secondary)
            #expect(controller.secondaryIsActive)
        }
    }

    @Test(arguments: [false, true])
    func rememberLayoutChangeStillUsesFolderOrDefaultValues(_ remember: Bool) async throws {
        try await withAppearanceLayoutFixture { fixture in
            let controller = try await fixture.distinctPanes()
            let pane = try #require(controller.companion)
            fixture.defaults.set(!remember, forKey: "rememberFolderLayout")
            fixture.defaults.set("tiles", forKey: "defaultViewMode")
            fixture.defaults.set("dateModified", forKey: "defaultIconGrouping")
            fixture.defaults.set("modified", forKey: "defaultSortField")
            fixture.defaults.set([fixture.primary.path: [
                "view": "tiles", "group": "kind", "groupDirection": "ascending", "groupDateUnit": "day",
                "sort": "created", "ascending": true, "size": 96.0
            ]], forKey: "folderLayouts")
            var primary = AppearancePaneState(controller.browser, options: controller.options)
            var secondary = AppearancePaneState(pane.browser, options: pane.options)
            primary.grouping = remember ? .kind : .dateModified
            primary.direction = remember ? .ascending : .descending
            primary.dateUnit = remember ? .day : .year
            primary.options.sort = remember ? .created : .modified
            primary.options.ascending = true
            primary.entries = primary.options.arrange(primary.entries)
            secondary.dateUnit = .year
            fixture.change("rememberFolderLayout", to: remember)
            await fixture.settle()
            #expect(AppearancePaneState(controller.browser, options: controller.options) == primary)
            #expect(AppearancePaneState(pane.browser, options: pane.options) == secondary)
            #expect(controller.saved.iconSize == 112)
            #expect(controller.saved.companionIconSize == 48)
        }
    }

    @Test func folderAndSavedTabRestorationKeepTheirOwnSizesAfterThemeChanges() async throws {
        try await withAppearanceLayoutFixture { fixture in
            fixture.defaults.set(true, forKey: "rememberFolderLayout")
            fixture.defaults.set([fixture.primary.path: [
                "view": "icons", "group": "kind", "groupDirection": "ascending", "groupDateUnit": "day",
                "size": 96.0, "sort": "modified", "ascending": true
            ]], forKey: "folderLayouts")
            let folderWindow = fixture.window()
            folderWindow.navigate(fixture.primary)
            await fixture.settle()
            #expect(folderWindow.browser.iconSize == 96)
            #expect(folderWindow.browser.viewMode == .icons)
            #expect(folderWindow.browser.iconGrouping == .kind)
            #expect(folderWindow.browser.groupDateUnit == .day)
            #expect(folderWindow.options.sort == .modified)
            var options = BrowseOptions()
            options.sort = .size
            options.ascending = false
            var companionOptions = BrowseOptions()
            companionOptions.ascending = false
            let saved = SavedTab(path: fixture.primary.path, options: options, icons: true,
                                 companionPath: fixture.secondary.path, viewMode: "tiles", iconGrouping: "size", iconSize: 112,
                                 companionViewMode: "list", companionOptions: companionOptions, companionIconSize: 48,
                                 companionIconGrouping: "name", groupDirection: "descending", companionGroupDirection: "descending",
                                 groupDateUnit: "month", companionGroupDateUnit: "day")
            let restored = fixture.window(saved: saved)
            await fixture.settle()
            let pane = try #require(restored.companion)
            #expect(restored.browser.iconSize == 112)
            #expect(restored.browser.viewMode == .tiles)
            #expect(restored.browser.iconGrouping == .size)
            #expect(restored.browser.groupDirection == .descending)
            #expect(restored.browser.groupDateUnit == .month)
            #expect(restored.options == options)
            #expect(pane.browser.iconSize == 48)
            #expect(pane.browser.viewMode == .list)
            #expect(pane.browser.iconGrouping == .name)
            #expect(pane.browser.groupDirection == .descending)
            #expect(pane.browser.groupDateUnit == .day)
            #expect(pane.options == companionOptions)
            let before = AppearancePaneState(restored.browser, options: restored.options)
            let companionBefore = AppearancePaneState(pane.browser, options: pane.options)
            let folderBefore = AppearancePaneState(folderWindow.browser, options: folderWindow.options)
            fixture.change("explorerTheme", to: "dark")
            await fixture.settle()
            #expect(AppearancePaneState(restored.browser, options: restored.options) == before)
            #expect(AppearancePaneState(pane.browser, options: pane.options) == companionBefore)
            #expect(AppearancePaneState(folderWindow.browser, options: folderWindow.options) == folderBefore)
        }
    }
}
}
