import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

@MainActor
private struct CreationGroupingFixture {
    let root: URL
    init() throws {
        root = try AppKitWindowTests.temporaryRoot("CreationGrouping-\(UUID().uuidString)")
    }
    func entry(_ name: String, created: Date) throws -> FileEntry {
        let url = root.appendingPathComponent(name)
        try Data([65]).write(to: url)
        try FileManager.default.setAttributes([.creationDate: created, .modificationDate: created.addingTimeInterval(86400)], ofItemAtPath: url.path)
        let entry = try FileEntry(url: url)
        try #require(entry.created == created)
        return entry
    }
    func cleanup() throws { try FileManager.default.removeItem(at: root) }
}

@MainActor
private func withCreationGroupingWindow(saved: SavedTab? = nil, _ body: (ExplorerWindow, UserDefaults) throws -> Void) async throws {
    let application = NSApplication.shared
    let previousDelegate = application.delegate
    let suite = "CreationGrouping-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.set(true, forKey: "rememberFolderLayout")
    let delegate = ExplorerApp()
    application.delegate = delegate
    let previousTabs = UserDefaults.standard.object(forKey: "tabs")
    let controller = ExplorerWindow(saved: saved, layoutDefaults: defaults, gitReader: { _ in nil })
    defer {
        defer { withExtendedLifetime(delegate) {} }
        controller.showHome()
        controller.companion?.stop()
        controller.companion?.address.current = nil
        controller.headerTabs.stopTracking()
        controller.window?.delegate = nil
        controller.close()
        application.delegate = previousDelegate
        UserDefaults.standard.set(previousTabs, forKey: "tabs")
        defaults.removePersistentDomain(forName: suite)
    }
    if let pane = controller.companion {
        let (listings, continuation) = AsyncThrowingStream<Void, Error>.makeStream()
        let changed = pane.changed
        let failed = pane.reportError
        defer { pane.changed = changed; pane.reportError = failed }
        pane.changed = {
            changed?()
            continuation.yield(())
            continuation.finish()
        }
        pane.reportError = { continuation.finish(throwing: $0) }
        for try await _ in listings { break }
        try Task.checkCancellation()
        _ = try #require(pane.location)
        pane.stop()
    }
    try body(controller, defaults)
}

@MainActor
private func creationGroupingPopup(in view: NSView, label: String) -> NSPopUpButton? {
    if let popup = view as? NSPopUpButton, popup.accessibilityLabel() == label { return popup }
    for child in view.subviews {
        if let popup = creationGroupingPopup(in: child, label: label) { return popup }
    }
    return nil
}

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct CreationGroupingTests {
    @Test func creationMenuAndPickerShareChoicesAndRouteOnlyToTheActivePane() async throws {
        let fixture = try CreationGroupingFixture(); defer { try? fixture.cleanup() }
        let saved = SavedTab(path: nil, options: BrowseOptions(), icons: true, companionPath: fixture.root.path, iconGrouping: "kind", companionIconGrouping: "kind", groupDirection: "ascending", companionGroupDirection: "descending")
        try await withCreationGroupingWindow(saved: saved) { controller, defaults in
            let primary = fixture.root.appendingPathComponent("Primary")
            try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
            controller.history.visit(primary)
            let pane = try #require(controller.companion)
            controller.browser.viewMode = .tiles
            pane.browser.viewMode = .list
            controller.options.sort = .modified
            controller.options.ascending = false
            pane.options.sort = .size
            let primaryOptions = controller.options
            let companionOptions = pane.options
            let menu = fileGroupingMenu(target: controller)
            let fields = menu.items.filter { $0.action == #selector(ExplorerWindow.changeIconGrouping(_:)) }
            let titles = ["None", "Kind", "Date Modified", "Name", "Size", "Date Created", "Tag", "Folder Path"]
            let raws = ["none", "kind", "dateModified", "name", "size", "dateCreated", "tags", "folderPath"]
            #expect(fields.map(\.title) == titles)
            #expect(fields.compactMap { $0.representedObject as? String } == raws)
            #expect(fields.allSatisfy { $0.target === controller })
            let created = try #require(fields.first { $0.representedObject as? String == "dateCreated" })
            for secondaryActive in [false, true] {
                controller.secondaryIsActive = secondaryActive
                let active = secondaryActive ? pane.browser : controller.browser
                let inactive = secondaryActive ? controller.browser : pane.browser
                active.iconGrouping = .kind
                inactive.iconGrouping = .size
                let direction = active.groupDirection
                let inactiveDirection = inactive.groupDirection
                #expect(controller.validateMenuItem(created))
                #expect(created.state == .off)
                menu.performActionForItem(at: menu.index(of: created))
                #expect(active.iconGrouping == .dateCreated)
                #expect(inactive.iconGrouping == .size)
                #expect(controller.validateMenuItem(created))
                #expect(created.state == .on)
                let picker = controller.makeLayoutPicker()
                picker.loadViewIfNeeded()
                let popup = try #require(creationGroupingPopup(in: picker.view, label: "Group by"))
                #expect(popup.itemTitles == titles)
                #expect(popup.itemArray.compactMap { $0.representedObject as? String } == raws)
                #expect(popup.selectedItem?.representedObject as? String == "dateCreated")
                for raw in ["kind", "dateCreated"] {
                    popup.selectItem(at: try #require(popup.itemArray.firstIndex { $0.representedObject as? String == raw }))
                    NSApp.sendAction(try #require(popup.action), to: popup.target, from: popup)
                    #expect(active.iconGrouping.rawValue == raw)
                    #expect(inactive.iconGrouping == .size)
                }
                #expect(active.groupDirection == direction)
                #expect(inactive.groupDirection == inactiveDirection)
                #expect(controller.options == primaryOptions)
                #expect(pane.options == companionOptions)
                #expect(controller.browser.viewMode == .tiles)
                #expect(pane.browser.viewMode == .list)
                let folder = secondaryActive ? fixture.root : primary
                let stored = try #require(defaults.dictionary(forKey: "folderLayouts")?[folder.path] as? [String: Any])
                #expect(stored["group"] as? String == "dateCreated")
                #expect(stored["groupDirection"] as? String == direction.rawValue)
                #expect(secondaryActive ? controller.saved.companionIconGrouping == "dateCreated" : controller.saved.iconGrouping == "dateCreated")
            }
        }
    }

    @Test func creationSettingsPersistTheRawValueAndDefaultAscendingWithoutChangingModifiedMigration() async throws {
        let fixture = try CreationGroupingFixture(); defer { try? fixture.cleanup() }
        try await withCreationGroupingWindow { controller, defaults in
            let previousAppearance = NSApp.appearance
            defer { NSApp.appearance = previousAppearance }
            defaults.set("dateCreated", forKey: "defaultIconGrouping")
            var changedKeys: [String] = []
            let settings = ExplorerSettings(defaults: defaults, terminalApps: [], currentFolder: { nil }) { _, key in changedKeys.append(key) }
            defer { settings.close() }
            let content = try #require(settings.window?.contentView)
            let tabs = try #require(content.subviews.compactMap { $0 as? NSTabView }.first)
            let layout = try #require(tabs.tabViewItems.first { $0.identifier as? String == "Layout" }?.view)
            let popup = try #require(creationGroupingPopup(in: layout, label: "Group by:"))
            let fields = fileGroupingMenu(target: controller).items.filter { $0.action == #selector(ExplorerWindow.changeIconGrouping(_:)) }
            #expect(popup.itemTitles == fields.map(\.title))
            #expect(popup.itemArray.compactMap { $0.representedObject as? String } == fields.compactMap { $0.representedObject as? String })
            #expect(popup.selectedItem?.representedObject as? String == "dateCreated")
            #expect(popup.titleOfSelectedItem == "Date Created")
            for raw in ["kind", "dateCreated"] {
                popup.selectItem(at: try #require(popup.itemArray.firstIndex { $0.representedObject as? String == raw }))
                NSApp.sendAction(try #require(popup.action), to: popup.target, from: popup)
                #expect(defaults.string(forKey: "defaultIconGrouping") == raw)
            }
            #expect(changedKeys == ["defaultIconGrouping", "defaultIconGrouping"])
            let values = settings.values
            values.apply(to: controller)
            #expect(controller.browser.iconGrouping == .dateCreated)
            #expect(controller.browser.groupDirection == .ascending)
            for raw in ["none", "kind", "dateModified", "name", "size", "dateCreated", "unknown"] {
                defaults.set([fixture.root.path: ["group": raw]], forKey: "folderLayouts")
                #expect(values.grouping(for: fixture.root).rawValue == (raw == "unknown" ? "none" : raw))
                #expect(values.groupDirection(for: fixture.root) == (raw == "dateModified" ? .descending : .ascending))
            }
            let browser = controller.browser
            browser.iconGrouping = .dateCreated
            browser.groupDirection = .descending
            values.saveGrouping(from: browser, folder: fixture.root)
            #expect(values.grouping(for: fixture.root) == .dateCreated)
            #expect(values.groupDirection(for: fixture.root) == .descending)
            defaults.set(false, forKey: "rememberFolderLayout")
            #expect(values.groupDirection(for: nil) == .ascending)
            defaults.set("dateModified", forKey: "defaultIconGrouping")
            #expect(values.groupDirection(for: nil) == .descending)
            defaults.set("unknown", forKey: "defaultIconGrouping")
            #expect(values.grouping(for: nil) == .none)
        }
    }

    @Test func creationSessionsRestoreIndependentRawValuesDirectionsAndUnknownFallbacks() async throws {
        let fixture = try CreationGroupingFixture(); defer { try? fixture.cleanup() }
        let cases: [(String, String, String?, String?)] = [
            ("dateCreated", "dateModified", nil, nil),
            ("dateModified", "dateCreated", nil, nil),
            ("dateCreated", "dateCreated", "descending", "ascending"),
            ("unknown", "unknown", "unknown", "unknown")
        ]
        for (primary, companion, primaryDirection, companionDirection) in cases {
            let saved = SavedTab(path: nil, options: BrowseOptions(), icons: true, companionPath: fixture.root.path, iconGrouping: primary, companionIconGrouping: companion, groupDirection: primaryDirection, companionGroupDirection: companionDirection)
            let decoded = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(saved))
            #expect(decoded.iconGrouping == primary)
            #expect(decoded.companionIconGrouping == companion)
            try await withCreationGroupingWindow(saved: decoded) { controller, _ in
                let pane = try #require(controller.companion)
                #expect(controller.browser.iconGrouping.rawValue == (primary == "unknown" ? "none" : primary))
                #expect(pane.browser.iconGrouping.rawValue == (companion == "unknown" ? "none" : companion))
                let expectedPrimary = FileGroupDirection(rawValue: primaryDirection ?? "") ?? (primary == "dateModified" ? .descending : .ascending)
                let expectedCompanion = FileGroupDirection(rawValue: companionDirection ?? "") ?? (companion == "dateModified" ? .descending : .ascending)
                #expect(controller.browser.groupDirection == expectedPrimary)
                #expect(pane.browser.groupDirection == expectedCompanion)
                #expect(controller.saved.iconGrouping == controller.browser.iconGrouping.rawValue)
                #expect(controller.saved.companionIconGrouping == pane.browser.iconGrouping.rawValue)
                #expect(controller.saved.groupDirection == expectedPrimary.rawValue)
                #expect(controller.saved.companionGroupDirection == expectedCompanion.rawValue)
            }
        }
    }

    @Test(arguments: [FileBrowser.ViewMode.icons, .list, .tiles])
    func creationSectionsKeepSelectionAndDragIndexesWhenDirectionChanges(_ mode: FileBrowser.ViewMode) throws {
        _ = NSApplication.shared
        let fixture = try CreationGroupingFixture(); defer { try? fixture.cleanup() }
        // Both dates stay well away from live relative-date boundaries, including midnight.
        let old = Date(timeIntervalSince1970: 946_684_800)
        let recent = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down) - 3 * 86400)
        let entries = try [fixture.entry("new.txt", created: recent), fixture.entry("old10.txt", created: old), fixture.entry("old2.txt", created: old)]
        let browser = FileBrowser()
        browser.loadViewIfNeeded()
        browser.viewMode = mode
        browser.display(entries, directory: fixture.root)
        browser.select(urls: [entries[0].url, entries[2].url])
        var selectionChanges = 0
        browser.selectionChanged = { _ in selectionChanges += 1 }
        browser.iconGrouping = .dateCreated
        for direction in FileGroupDirection.allCases {
            browser.groupDirection = direction
            let oldSection = direction == .ascending ? 0 : 1
            let recentSection = 1 - oldSection
            #expect(browser.numberOfSections(in: browser.collection) == 2)
            #expect(browser.collectionView(browser.collection, numberOfItemsInSection: oldSection) == 2)
            #expect(browser.collectionView(browser.collection, numberOfItemsInSection: recentSection) == 1)
            let header = try #require(browser.collectionView(browser.collection, viewForSupplementaryElementOfKind: NSCollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: oldSection)) as? FileGroupHeader)
            #expect(header.accessibilityLabel() == "Year \(Calendar(identifier: .gregorian).component(.year, from: old)), 2 items")
            #expect(browser.collection.selectionIndexPaths == [IndexPath(item: 1, section: oldSection), IndexPath(item: 0, section: recentSection)])
            #expect(Set(browser.selected.map(\.id)) == Set([entries[0].id, entries[2].id]))
            for (item, entry) in entries.dropFirst().enumerated() {
                let writer = browser.collectionView(browser.collection, pasteboardWriterForItemAt: IndexPath(item: item, section: oldSection)) as? NSURL
                #expect(writer as URL? == entry.url)
            }
            #expect(browser.entries == entries)
            #expect(browser.viewMode == mode)
        }
        browser.iconGrouping = .none
        #expect(browser.collection.selectionIndexPaths == [IndexPath(item: 0, section: 0), IndexPath(item: 2, section: 0)])
        #expect(selectionChanges == 0)
    }
}
}
