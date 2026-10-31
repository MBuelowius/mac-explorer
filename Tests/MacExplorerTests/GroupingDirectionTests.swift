import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

@MainActor
private struct DirectionFixture {
    let root: URL
    init() throws {
        root = try AppKitWindowTests.temporaryRoot("GroupingDirection-\(UUID().uuidString)")
    }
    func entry(_ name: String) throws -> FileEntry {
        let url = root.appendingPathComponent(name)
        try Data([65]).write(to: url)
        return try FileEntry(url: url)
    }
    func cleanup() throws { try FileManager.default.removeItem(at: root) }
}

@MainActor
private func withDirectionWindow(saved: SavedTab? = nil, configure: (UserDefaults) -> Void = { _ in }, _ body: @MainActor (ExplorerWindow, UserDefaults) async throws -> Void) async throws {
    let application = NSApplication.shared
    let previousDelegate = application.delegate
    let suite = "GroupingDirection-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let isolated: [String: Any] = [
        "tabs": Data(), "favorites": [String](), "recent": [String](), "recentFolders": [String](),
        "tagNames": [String](), "tagColors": [String: Int](),
        "home.widgets.hidden": ["Cloud Drives", "Locations", "Devices and Drives", "Recent Files"],
        "sidebar.sections.hidden": ["Useful Locations", "Cloud Drives", "Locations", "Tags"],
        "adaptiveLayout": false, "adaptiveFolderLayouts": [String: Bool](),
        "alwaysOpenDualPane": false, "showPreviewPane": false
    ]
    let preferences = isolated.keys.map { ($0, UserDefaults.standard.object(forKey: $0)) }
    for (key, value) in isolated { UserDefaults.standard.set(value, forKey: key); defaults.set(value, forKey: key) }
    defaults.set(true, forKey: "rememberFolderLayout")
    configure(defaults)
    let delegate = ExplorerApp()
    application.delegate = delegate
    let controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, gitReader: { _ in nil }, standardLocations: { [] })
    let window = try #require(controller.window)
    window.isReleasedWhenClosed = false
    controller.address.readFolders = { _, _ in [] }
    controller.companion?.address.readFolders = { _, _ in [] }
    defer {
        application.delegate = previousDelegate
        for (key, value) in preferences { UserDefaults.standard.set(value, forKey: key) }
        defaults.removePersistentDomain(forName: suite)
        withExtendedLifetime(delegate) {}
    }
    @MainActor func closeWindow() async {
        var tasks = [controller.listingTask, controller.gitTask, controller.companion?.gitTask, controller.companion?.task].compactMap { $0 }
        tasks += Array(controller.address.folderTasks.values)
        if let pane = controller.companion { tasks += Array(pane.address.folderTasks.values) }
        controller.windowWillClose(Notification(name: NSWindow.willCloseNotification))
        window.delegate = nil
        controller.close()
        for task in tasks { task.cancel() }
        for task in tasks { await task.value }
    }
    #expect(!window.isReleasedWhenClosed)
    await controller.companion?.task?.value
    do { try await body(controller, defaults) }
    catch { await closeWindow(); throw error }
    await closeWindow()
}

@MainActor
private func directionPopup(in view: NSView, label: String) -> NSPopUpButton? {
    if let popup = view as? NSPopUpButton, popup.accessibilityLabel() == label { return popup }
    for child in view.subviews {
        if let popup = directionPopup(in: child, label: label) { return popup }
    }
    return nil
}

extension AppKitWindowTests {
@Suite(.serialized) @MainActor
struct GroupingDirectionTests {
    @Test func emptyPrimarySearchFocusRoutesCommandsBackFromCompanion() async throws {
        let fixture = try DirectionFixture(); defer { try? fixture.cleanup() }
        try await withDirectionWindow { controller, _ in
            controller.history.visit(fixture.root)
            controller.browser.iconGrouping = .dateModified
            let pane = CompanionPane(standardLocations: { [] })
            pane.browser.iconGrouping = .name
            controller.companion = pane
            controller.search.searchField.isEnabled = true
            let window = try #require(controller.window)
            for _ in 0..<2 {
                controller.secondaryIsActive = true
                window.makeFirstResponder(nil)
                #expect(window.makeFirstResponder(controller.search.searchField))
                #expect(controller.search.searchField.stringValue.isEmpty)
                #expect(!controller.secondaryIsActive)
                let menu = fileGroupingMenu(target: controller)
                let descending = try #require(menu.items.first { $0.representedObject as? String == "descending" })
                controller.changeGroupDirection(descending)
                #expect(controller.browser.groupDirection == .descending)
                #expect(pane.browser.groupDirection == .ascending)
            }
        }
    }

    @Test(arguments: [FileBrowser.ViewMode.icons, .list, .tiles])
    func sectionDirectionKeepsSelectionCountsItemOrderAndFocus(_ mode: FileBrowser.ViewMode) throws {
        _ = NSApplication.shared
        let fixture = try DirectionFixture(); defer { try? fixture.cleanup() }
        let entries = try ["Beta.txt", "Alpha10.txt", "Alpha2.txt"].map { try fixture.entry($0) }
        let browser = FileBrowser()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = browser
        defer { window.close() }
        browser.viewMode = mode
        browser.display(entries, directory: fixture.root)
        browser.iconGrouping = .name
        browser.select(urls: [entries[0].url, entries[2].url])
        #expect(window.makeFirstResponder(browser.collection))
        var selectionChanges = 0
        browser.selectionChanged = { _ in selectionChanges += 1 }
        browser.groupDirection = .descending
        #expect(browser.entries == entries)
        #expect(browser.viewMode == mode)
        #expect(window.firstResponder === browser.collection)
        #expect(browser.preferredFirstResponder === browser.collection)
        #expect(browser.numberOfSections(in: browser.collection) == 2)
        #expect(browser.collectionView(browser.collection, numberOfItemsInSection: 0) == 1)
        #expect(browser.collectionView(browser.collection, numberOfItemsInSection: 1) == 2)
        let header = try #require(browser.collectionView(browser.collection, viewForSupplementaryElementOfKind: NSCollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: 1)) as? FileGroupHeader)
        #expect(header.label.stringValue == "A")
        #expect(header.countLabel.stringValue == "2 items")
        #expect(header.accessibilityLabel() == "A, 2 items")
        #expect(browser.collection.selectionIndexPaths == [IndexPath(item: 0, section: 0), IndexPath(item: 1, section: 1)])
        for (item, entry) in [entries[1], entries[2]].enumerated() {
            let writer = browser.collectionView(browser.collection, pasteboardWriterForItemAt: IndexPath(item: item, section: 1)) as? NSURL
            #expect(writer as URL? == entry.url)
        }
        let selection = Set(browser.selected.map(\.id))
        browser.iconGrouping = .none
        #expect(browser.groupDirection == .descending)
        #expect(browser.collection.selectionIndexPaths == [IndexPath(item: 0, section: 0), IndexPath(item: 2, section: 0)])
        let layout = try #require(browser.collection.collectionViewLayout as? NSCollectionViewFlowLayout)
        #expect(layout.headerReferenceSize == .zero)
        browser.iconGrouping = .name
        #expect(browser.collection.selectionIndexPaths == [IndexPath(item: 0, section: 0), IndexPath(item: 1, section: 1)])
        browser.groupDirection = .ascending
        #expect(browser.collection.selectionIndexPaths == [IndexPath(item: 0, section: 1), IndexPath(item: 1, section: 0)])
        #expect(Set(browser.selected.map(\.id)) == selection)
        #expect(selectionChanges == 0)
        #expect(window.firstResponder === browser.collection)
        browser.display([], directory: fixture.root)
        browser.groupDirection = .descending
        #expect(browser.numberOfSections(in: browser.collection) == 0)
        #expect(browser.selected.isEmpty)
    }

    @Test func menuAndPickerRouteDirectionOnlyToTheActivePane() async throws {
        let fixture = try DirectionFixture(); defer { try? fixture.cleanup() }
        try await withDirectionWindow { controller, defaults in
            controller.navigate(fixture.root)
            await controller.listingTask?.value
            try #require(controller.history.current == fixture.root)
            controller.browser.iconGrouping = .name
            controller.browser.viewMode = .tiles
            controller.options.ascending = false
            let secondary = CompanionPane(standardLocations: { [] })
            controller.companion = secondary
            secondary.address.readFolders = { _, _ in [] }
            let secondaryFolder = fixture.root.appendingPathComponent("Second", isDirectory: true)
            try FileManager.default.createDirectory(at: secondaryFolder, withIntermediateDirectories: false)
            secondary.navigate(secondaryFolder)
            await secondary.task?.value
            try #require(secondary.location == secondaryFolder)
            secondary.browser.iconGrouping = .size
            secondary.browser.viewMode = .list
            secondary.browser.groupDirection = .descending
            secondary.options.sort = .size
            let primaryOptions = controller.options
            let secondaryOptions = secondary.options
            let menu = fileGroupingMenu(target: controller)
            let directions = menu.items.filter { $0.action == #selector(ExplorerWindow.changeGroupDirection(_:)) }
            #expect(directions.map(\.title) == ["Group Ascending", "Group Descending"])
            #expect(directions.allSatisfy { $0.target === controller })
            let ascending = try #require(directions.first)
            let descending = try #require(directions.last)
            #expect(controller.validateMenuItem(ascending))
            #expect(ascending.state == .on)
            menu.performActionForItem(at: menu.index(of: descending))
            #expect(controller.browser.groupDirection == .descending)
            #expect(secondary.browser.groupDirection == .descending)
            let savedFolder = try #require(defaults.dictionary(forKey: "folderLayouts")?[fixture.root.path] as? [String: Any])
            #expect(savedFolder["groupDirection"] as? String == "descending")
            #expect(savedFolder["group"] as? String == "name")
            for secondaryActive in [false, true] {
                controller.secondaryIsActive = secondaryActive
                let active = secondaryActive ? secondary.browser : controller.browser
                let inactive = secondaryActive ? controller.browser : secondary.browser
                let inactiveDirection = inactive.groupDirection
                menu.performActionForItem(at: menu.index(of: ascending))
                #expect(active.groupDirection == .ascending)
                #expect(inactive.groupDirection == inactiveDirection)
                let picker = controller.makeLayoutPicker()
                picker.loadViewIfNeeded()
                let order = try #require(directionPopup(in: picker.view, label: "Group order"))
                #expect(order.isEnabled)
                #expect(order.itemTitles == ["Ascending", "Descending"])
                #expect(order.indexOfSelectedItem == 0)
                #expect(order.focusRingType != .none)
                order.selectItem(at: 1)
                NSApp.sendAction(try #require(order.action), to: order.target, from: order)
                #expect(active.groupDirection == .descending)
                #expect(inactive.groupDirection == inactiveDirection)
                _ = controller.validateMenuItem(descending)
                #expect(descending.state == .on)
                #expect(controller.options == primaryOptions)
                #expect(secondary.options == secondaryOptions)
                #expect(controller.browser.viewMode == .tiles)
                #expect(secondary.browser.viewMode == .list)
            }
            controller.secondaryIsActive = false
            menu.performActionForItem(at: menu.index(of: ascending))
            #expect(controller.saved.groupDirection == "ascending")
            #expect(controller.saved.companionGroupDirection == "descending")
            controller.secondaryIsActive = true
            let invalid = NSMenuItem(title: "Unknown", action: #selector(ExplorerWindow.changeGroupDirection(_:)), keyEquivalent: "")
            invalid.representedObject = "unknown"
            #expect(!controller.validateMenuItem(invalid))
            controller.changeGroupDirection(invalid)
            #expect(secondary.browser.groupDirection == .descending)
        }
    }

    @Test func noneDisablesDirectionAndRegroupingRetainsIt() async throws {
        let fixture = try DirectionFixture(); defer { try? fixture.cleanup() }
        try await withDirectionWindow { controller, _ in
            controller.history.visit(fixture.root)
            controller.browser.groupDirection = .descending
            let menu = fileGroupingMenu(target: controller)
            let ascending = try #require(menu.items.first { $0.action == #selector(ExplorerWindow.changeGroupDirection(_:)) })
            #expect(!controller.validateMenuItem(ascending))
            controller.changeGroupDirection(ascending)
            #expect(controller.browser.groupDirection == .descending)
            let picker = controller.makeLayoutPicker()
            picker.loadViewIfNeeded()
            let grouping = try #require(directionPopup(in: picker.view, label: "Group by"))
            let order = try #require(directionPopup(in: picker.view, label: "Group order"))
            #expect(!order.isEnabled)
            #expect(order.indexOfSelectedItem == 1)
            for raw in ["name", "none", "size"] {
                let index = try #require(grouping.itemArray.firstIndex { $0.representedObject as? String == raw })
                grouping.selectItem(at: index)
                NSApp.sendAction(try #require(grouping.action), to: grouping.target, from: grouping)
                #expect(order.isEnabled == (raw != "none"))
                #expect(controller.browser.groupDirection == .descending)
                #expect(order.indexOfSelectedItem == 1)
                #expect(controller.validateMenuItem(ascending) == (raw != "none"))
            }
            order.selectItem(at: 0)
            NSApp.sendAction(try #require(order.action), to: order.target, from: order)
            #expect(controller.browser.groupDirection == .ascending)
        }
    }

    @Test func folderDirectionPersistenceKeepsSortSettingsAndLegacyDefaults() async throws {
        let fixture = try DirectionFixture(); defer { try? fixture.cleanup() }
        try await withDirectionWindow { controller, defaults in
            controller.history.visit(fixture.root)
            let other = fixture.root.appendingPathComponent("Other")
            let values = ExplorerSettingsValues(defaults: defaults)
            defaults.set([fixture.root.path: ["group": "size", "sort": "modified", "ascending": false], other.path: ["group": "name", "groupDirection": "ascending"]], forKey: "folderLayouts")
            #expect(values.groupDirection(for: fixture.root, fallback: .descending) == .ascending)
            controller.browser.iconGrouping = .size
            controller.browser.groupDirection = .descending
            values.saveGrouping(from: controller.browser, folder: fixture.root)
            let stored = try #require(defaults.dictionary(forKey: "folderLayouts")?[fixture.root.path] as? [String: Any])
            #expect(stored["groupDirection"] as? String == "descending")
            #expect(stored["sort"] as? String == "modified")
            #expect(stored["ascending"] as? Bool == false)
            #expect(values.groupDirection(for: other) == .ascending)
            values.apply(to: controller)
            #expect(controller.browser.groupDirection == .descending)
            #expect(controller.options.sort == .modified)
            #expect(!controller.options.ascending)
            controller.rememberFolderLayout()
            #expect(values.groupDirection(for: fixture.root) == .descending)
            controller.navigate(other)
            // Destination preferences apply only after a listing is accepted.
            #expect(controller.browser.groupDirection == .descending)
            #expect(controller.browser.iconGrouping == .size)
            #expect(controller.history.current == fixture.root.standardizedFileURL)
            controller.showHome()
            controller.history.visit(fixture.root)
            controller.browser.groupDirection = .descending
            controller.openCompanion(fixture.root)
            let pane = try #require(controller.companion)
            pane.address.readFolders = { _, _ in [] }
            await pane.task?.value
            try #require(pane.location == fixture.root)
            pane.stop()
            #expect(pane.browser.groupDirection == .descending)
            pane.restoreGrouping?(fixture.root)
            #expect(pane.browser.groupDirection == .descending)
            pane.restoreGrouping?(other)
            #expect(pane.browser.groupDirection == .ascending)
            #expect(controller.browser.groupDirection == .descending)
            pane.browser.iconGrouping = .none
            pane.browser.groupDirection = .descending
            values.saveGrouping(from: pane.browser, folder: other)
            #expect(values.grouping(for: other) == .none)
            #expect(values.groupDirection(for: other) == .descending)
            defaults.set(false, forKey: "rememberFolderLayout")
            #expect(values.groupDirection(for: fixture.root) == .ascending)
            #expect(values.groupDirection(for: fixture.root, fallback: .descending) == .descending)
        }
    }

    @Test func sessionRestoreDefaultsOldDirectionsAndKeepsPanesIndependent() async throws {
        let fixture = try DirectionFixture(); defer { try? fixture.cleanup() }
        for (primaryDirection, companionDirection) in [("ascending", "descending"), ("descending", "ascending"), ("unknown", "unknown")] {
            var options = BrowseOptions()
            options.ascending = false
            let saved = SavedTab(path: nil, options: options, icons: true, companionPath: fixture.root.path, iconGrouping: "name", companionOptions: BrowseOptions(), companionIconGrouping: "size", groupDirection: primaryDirection, companionGroupDirection: companionDirection)
            let decoded = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(saved))
            try await withDirectionWindow(saved: decoded) { controller, _ in
                let pane = try #require(controller.companion)
                #expect(controller.browser.groupDirection.rawValue == (primaryDirection == "unknown" ? "ascending" : primaryDirection))
                #expect(pane.browser.groupDirection.rawValue == (companionDirection == "unknown" ? "ascending" : companionDirection))
                #expect(controller.options == options)
                #expect(pane.options == BrowseOptions())
                #expect(controller.saved.companionGroupDirection == pane.browser.groupDirection.rawValue)
                #expect(controller.saved.groupDirection == controller.browser.groupDirection.rawValue)
            }
        }
        let legacy = SavedTab(path: nil, options: BrowseOptions(), icons: true, companionPath: fixture.root.path, iconGrouping: "kind")
        let decoded = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(legacy))
        try await withDirectionWindow(saved: decoded, configure: { defaults in
            defaults.set([fixture.root.path: ["groupDirection": "descending"]], forKey: "folderLayouts")
        }) { controller, _ in
            #expect(controller.browser.groupDirection == .ascending)
            #expect(controller.companion?.browser.groupDirection == .ascending)
        }
    }

    @Test func legacyDateLayoutsKeepNewestFirstUntilAnExplicitDirectionIsSaved() async throws {
        let fixture = try DirectionFixture(); defer { try? fixture.cleanup() }
        let legacy = SavedTab(path: nil, options: BrowseOptions(), icons: true, companionPath: fixture.root.path, iconGrouping: "dateModified", companionIconGrouping: "dateModified")
        try await withDirectionWindow(saved: legacy) { controller, defaults in
            #expect(controller.browser.groupDirection == .descending)
            #expect(controller.companion?.browser.groupDirection == .descending)
            let values = ExplorerSettingsValues(defaults: defaults)
            defaults.set([fixture.root.path: ["group": "dateModified"]], forKey: "folderLayouts")
            #expect(values.groupDirection(for: fixture.root, fallback: .ascending) == .descending)
            controller.browser.iconGrouping = .dateModified
            controller.browser.groupDirection = .ascending
            values.saveGrouping(from: controller.browser, folder: fixture.root)
            #expect(values.groupDirection(for: fixture.root) == .ascending)
            defaults.set("dateModified", forKey: "defaultIconGrouping")
            defaults.set(false, forKey: "rememberFolderLayout")
            #expect(values.groupDirection(for: nil) == .descending)
        }
        var explicit = legacy
        explicit.groupDirection = "ascending"
        explicit.companionGroupDirection = "ascending"
        try await withDirectionWindow(saved: explicit) { controller, _ in
            #expect(controller.browser.groupDirection == .ascending)
            #expect(controller.companion?.browser.groupDirection == .ascending)
        }
    }
}
}
