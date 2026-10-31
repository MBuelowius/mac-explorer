import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

@MainActor
private struct TagGroupingFixture {
    let root: URL
    init() throws {
        root = try AppKitWindowTests.temporaryRoot("TagGrouping-\(UUID().uuidString)")
    }
    func entry(_ name: String, tags: [FileTag]) throws -> FileEntry {
        let url = root.appendingPathComponent(name)
        try Data([65]).write(to: url)
        try FileTags.write(tags, to: url)
        let entry = try FileEntry(url: url)
        try #require(entry.tags == tags)
        return entry
    }
    func cleanup() throws { try FileManager.default.removeItem(at: root) }
}

@MainActor
private func withTagGroupingWindow(saved: SavedTab? = nil, _ body: (ExplorerWindow, UserDefaults) throws -> Void) async throws {
    let application = NSApplication.shared
    let previousDelegate = application.delegate
    let previousAppearance = application.appearance
    let previousTabs = UserDefaults.standard.object(forKey: "tabs")
    let suite = "TagGrouping-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.set(true, forKey: "rememberFolderLayout")
    let delegate = ExplorerApp()
    application.delegate = delegate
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
        application.appearance = previousAppearance
        UserDefaults.standard.set(previousTabs, forKey: "tabs")
        defaults.removePersistentDomain(forName: suite)
    }
    let window = try #require(controller.window)
    window.isReleasedWhenClosed = false
    if let pane = controller.companion {
        let (listings, continuation) = AsyncThrowingStream<Void, Error>.makeStream()
        let changed = pane.changed, failed = pane.reportError
        defer { pane.changed = changed; pane.reportError = failed }
        pane.changed = { changed?(); continuation.yield(()); continuation.finish() }
        pane.reportError = { continuation.finish(throwing: $0) }
        for try await _ in listings { break }
        try Task.checkCancellation()
        _ = try #require(pane.location)
        pane.stop()
    }
    try body(controller, defaults)
}

@MainActor
private func tagGroupingPopup(in view: NSView, label: String) -> NSPopUpButton? {
    if let popup = view as? NSPopUpButton, popup.accessibilityLabel() == label { return popup }
    for child in view.subviews {
        if let popup = tagGroupingPopup(in: child, label: label) { return popup }
    }
    return nil
}

@MainActor
private func selectTagGroupingValue(_ raw: String, in popup: NSPopUpButton) throws {
    popup.selectItem(at: try #require(popup.itemArray.firstIndex { $0.representedObject as? String == raw }))
    #expect(NSApp.sendAction(try #require(popup.action), to: popup.target, from: popup))
}

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct TagGroupingTests {
    @Test func sharedMenuAndPickerExposeTagAndRouteOnlyToTheActivePane() async throws {
        let fixture = try TagGroupingFixture(); defer { try? fixture.cleanup() }
        let saved = SavedTab(path: nil, options: BrowseOptions(), icons: true, companionPath: fixture.root.path, iconGrouping: "kind", companionIconGrouping: "kind", groupDirection: "ascending", companionGroupDirection: "descending", groupDateUnit: "day", companionGroupDateUnit: "month")
        try await withTagGroupingWindow(saved: saved) { controller, defaults in
            let primary = fixture.root.appendingPathComponent("Primary")
            try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
            controller.history.visit(primary)
            let pane = try #require(controller.companion)
            controller.browser.viewMode = .tiles
            pane.browser.viewMode = .list
            controller.options.sort = .modified
            controller.options.ascending = false
            pane.options.sort = .size
            let primaryOptions = controller.options, companionOptions = pane.options
            let menu = fileGroupingMenu(target: controller)
            let fields = menu.items.filter { $0.action == #selector(ExplorerWindow.changeIconGrouping(_:)) }
            #expect(fields.map(\.title) == ["None", "Kind", "Date Modified", "Name", "Size", "Date Created", "Tag", "Folder Path"])
            #expect(fields.compactMap { $0.representedObject as? String } == FileGrouping.allCases.map(\.rawValue))
            let tag = try #require(fields.first { $0.representedObject as? String == "tags" })
            #expect(tag.target === controller)
            #expect(tag.tag == FileGrouping.allCases.firstIndex(of: .tags))
            #expect(tag.submenu == nil)
            for field in [FileGrouping.dateModified, .dateCreated] {
                #expect(fields.first { $0.representedObject as? String == field.rawValue }?.submenu?.items.map(\.title) == ["Year", "Month", "Day"])
            }
            for secondaryActive in [false, true] {
                controller.secondaryIsActive = secondaryActive
                let active = secondaryActive ? pane.browser : controller.browser
                let inactive = secondaryActive ? controller.browser : pane.browser
                active.iconGrouping = .kind
                inactive.iconGrouping = .size
                let direction = active.groupDirection, inactiveDirection = inactive.groupDirection
                let unit = active.groupDateUnit, inactiveUnit = inactive.groupDateUnit
                #expect(controller.validateMenuItem(tag))
                #expect(tag.state == .off)
                menu.performActionForItem(at: menu.index(of: tag))
                #expect(active.iconGrouping == .tags)
                #expect(controller.validateMenuItem(tag))
                #expect(tag.state == .on)
                let picker = controller.makeLayoutPicker()
                picker.loadViewIfNeeded()
                let grouping = try #require(tagGroupingPopup(in: picker.view, label: "Group by"))
                let order = try #require(tagGroupingPopup(in: picker.view, label: "Group order"))
                let dateUnit = try #require(tagGroupingPopup(in: picker.view, label: "Date unit"))
                #expect(grouping.itemTitles == fields.map(\.title))
                #expect(grouping.itemArray.compactMap { $0.representedObject as? String } == FileGrouping.allCases.map(\.rawValue))
                #expect(grouping.selectedItem?.representedObject as? String == "tags")
                #expect(order.isEnabled)
                #expect(!dateUnit.isEnabled)
                #expect(grouping.focusRingType != .none)
                try selectTagGroupingValue("kind", in: grouping)
                try selectTagGroupingValue("tags", in: grouping)
                #expect(active.iconGrouping == .tags)
                #expect(inactive.iconGrouping == .size)
                #expect(active.groupDirection == direction)
                #expect(inactive.groupDirection == inactiveDirection)
                #expect(active.groupDateUnit == unit)
                #expect(inactive.groupDateUnit == inactiveUnit)
                #expect(controller.options == primaryOptions)
                #expect(pane.options == companionOptions)
                #expect(controller.browser.viewMode == .tiles)
                #expect(pane.browser.viewMode == .list)
                let folder = secondaryActive ? fixture.root : primary
                let stored = try #require(defaults.dictionary(forKey: "folderLayouts")?[folder.path] as? [String: Any])
                #expect(stored["group"] as? String == "tags")
                #expect(stored["groupDirection"] as? String == direction.rawValue)
                #expect(stored["groupDateUnit"] as? String == unit.rawValue)
            }
        }
    }

    @Test func settingsExposeTagAndPersistItsDefaultWithoutChangingCalendarPreferences() async throws {
        try await withTagGroupingWindow { controller, defaults in
            defaults.set("tags", forKey: "defaultIconGrouping")
            defaults.set("month", forKey: "defaultGroupDateUnit")
            var changedKeys: [String] = []
            let settings = ExplorerSettings(defaults: defaults, terminalApps: [], currentFolder: { nil }) { _, key in changedKeys.append(key) }
            defer { settings.close() }
            let content = try #require(settings.window?.contentView)
            let tabs = try #require(content.subviews.compactMap { $0 as? NSTabView }.first)
            let layout = try #require(tabs.tabViewItems.first { $0.identifier as? String == "Layout" }?.view)
            let grouping = try #require(tagGroupingPopup(in: layout, label: "Group by:"))
            let fields = fileGroupingMenu(target: controller).items.filter { $0.action == #selector(ExplorerWindow.changeIconGrouping(_:)) }
            #expect(grouping.itemTitles == fields.map(\.title))
            #expect(grouping.itemArray.compactMap { $0.representedObject as? String } == FileGrouping.allCases.map(\.rawValue))
            #expect(grouping.titleOfSelectedItem == "Tag")
            try selectTagGroupingValue("dateModified", in: grouping)
            try selectTagGroupingValue("tags", in: grouping)
            #expect(changedKeys == ["defaultIconGrouping", "defaultIconGrouping"])
            #expect(defaults.string(forKey: "defaultIconGrouping") == "tags")
            #expect(defaults.string(forKey: "defaultGroupDateUnit") == "month")
            settings.values.apply(to: controller)
            #expect(controller.browser.iconGrouping == .tags)
            #expect(controller.browser.groupDirection == .ascending)
            #expect(controller.browser.groupDateUnit == .month)
            #expect(FileGrouping.dateModified.legacyDirection == .descending)
        }
    }

    @Test func folderAndSessionStateKeepTagGroupingIndependentInEachPane() async throws {
        let fixture = try TagGroupingFixture(); defer { try? fixture.cleanup() }
        for primaryHasTags in [true, false] {
            let primaryRaw = primaryHasTags ? "tags" : "dateCreated"
            let companionRaw = primaryHasTags ? "dateCreated" : "tags"
            var primaryOptions = BrowseOptions()
            primaryOptions.sort = .tags
            primaryOptions.ascending = false
            var companionOptions = BrowseOptions()
            companionOptions.sort = .size
            let saved = SavedTab(path: nil, options: primaryOptions, icons: true, companionPath: fixture.root.path, iconGrouping: primaryRaw, companionOptions: companionOptions, companionIconGrouping: companionRaw, groupDirection: "descending", companionGroupDirection: "ascending", groupDateUnit: "day", companionGroupDateUnit: "month")
            let decoded = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(saved))
            try await withTagGroupingWindow(saved: decoded) { controller, defaults in
                let pane = try #require(controller.companion)
                #expect(controller.browser.iconGrouping.rawValue == primaryRaw)
                #expect(pane.browser.iconGrouping.rawValue == companionRaw)
                #expect(controller.browser.groupDirection == .descending)
                #expect(pane.browser.groupDirection == .ascending)
                #expect(controller.browser.groupDateUnit == .day)
                #expect(pane.browser.groupDateUnit == .month)
                #expect(controller.options == primaryOptions)
                #expect(pane.options == companionOptions)
                let roundTrip = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(controller.saved))
                #expect(roundTrip.iconGrouping == primaryRaw)
                #expect(roundTrip.companionIconGrouping == companionRaw)
                #expect(roundTrip.groupDirection == "descending")
                #expect(roundTrip.companionGroupDirection == "ascending")
                let other = fixture.root.appendingPathComponent("Other")
                defaults.set([other.path: ["group": "tags", "groupDirection": "descending", "groupDateUnit": "day", "sort": "size", "ascending": false]], forKey: "folderLayouts")
                pane.restoreGrouping?(other)
                #expect(pane.browser.iconGrouping == .tags)
                #expect(pane.browser.groupDirection == .descending)
                #expect(pane.browser.groupDateUnit == .day)
                #expect(controller.browser.iconGrouping.rawValue == primaryRaw)
                let values = ExplorerSettingsValues(defaults: defaults)
                values.saveGrouping(from: controller.browser, folder: fixture.root)
                pane.browser.groupDirection = .ascending
                values.saveGrouping(from: pane.browser, folder: other)
                #expect(values.grouping(for: fixture.root).rawValue == primaryRaw)
                #expect(values.groupDirection(for: fixture.root) == .descending)
                #expect(values.grouping(for: other) == .tags)
                #expect(values.groupDirection(for: other) == .ascending)
                let stored = try #require(defaults.dictionary(forKey: "folderLayouts")?[other.path] as? [String: Any])
                #expect(stored["sort"] as? String == "size")
                #expect(stored["ascending"] as? Bool == false)
                defaults.set(false, forKey: "rememberFolderLayout")
                defaults.set("tags", forKey: "defaultIconGrouping")
                #expect(values.grouping(for: other) == .tags)
                #expect(values.groupDirection(for: other) == .ascending)
            }
        }
    }

    @Test(arguments: [FileBrowser.ViewMode.icons, .list, .tiles])
    func collectionMappingKeepsSelectedIDsAcrossDirectionAndRegrouping(_ mode: FileBrowser.ViewMode) throws {
        _ = NSApplication.shared
        let fixture = try TagGroupingFixture(); defer { try? fixture.cleanup() }
        let entries = try [
            fixture.entry("zulu.txt", tags: [FileTag("Zulu"), FileTag("Alpha")]),
            fixture.entry("alpha10.txt", tags: [FileTag("Alpha", color: 6)]),
            fixture.entry("alpha2.txt", tags: [FileTag("Alpha", color: 4)]),
            fixture.entry("none.txt", tags: []),
            fixture.entry("named.txt", tags: [FileTag("Untagged")])
        ]
        let browser = FileBrowser()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = browser
        defer { window.close() }
        browser.viewMode = mode
        browser.display(entries, directory: fixture.root)
        browser.select(urls: [entries[0].url, entries[2].url, entries[3].url, entries[4].url])
        let selectedIDs = Set(browser.selected.map(\.id))
        #expect(window.makeFirstResponder(browser.collection))
        var selectionChanges = 0
        browser.selectionChanged = { _ in selectionChanges += 1 }
        browser.iconGrouping = .tags
        for direction in FileGroupDirection.allCases {
            browser.groupDirection = direction
            // Independent entry-index lists also distinguish the two identically titled headers.
            let ascending = [[1, 2], [4], [3], [0]]
            let sections = direction == .ascending ? ascending : Array(ascending.reversed())
            #expect(browser.numberOfSections(in: browser.collection) == sections.count)
            var expectedSelection: Set<IndexPath> = []
            var total = 0
            for (section, indexes) in sections.enumerated() {
                let count = browser.collectionView(browser.collection, numberOfItemsInSection: section)
                #expect(count == indexes.count)
                total += count
                let header = try #require(browser.collectionView(browser.collection, viewForSupplementaryElementOfKind: NSCollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section)) as? FileGroupHeader)
                let title = entries[indexes[0]].tags.first?.name ?? NSLocalizedString("Untagged", comment: "")
                #expect(header.label.stringValue == title)
                #expect(header.countLabel.stringValue == (count == 1 ? "1 item" : "\(count) items"))
                #expect(header.accessibilityLabel() == "\(title), \(header.countLabel.stringValue)")
                for (item, index) in indexes.enumerated() {
                    let indexPath = IndexPath(item: item, section: section)
                    if selectedIDs.contains(entries[index].id) { expectedSelection.insert(indexPath) }
                    let writer = browser.collectionView(browser.collection, pasteboardWriterForItemAt: indexPath) as? NSURL
                    #expect(writer as URL? == entries[index].url)
                }
            }
            #expect(total == entries.count)
            #expect(browser.collection.selectionIndexPaths == expectedSelection)
            #expect(Set(browser.selected.map(\.id)) == selectedIDs)
            #expect(browser.entries == entries)
            #expect(browser.viewMode == mode)
            #expect(window.firstResponder === browser.collection)
        }
        #expect(selectionChanges == 0)
        browser.collection.selectionIndexPaths = [IndexPath(item: 0, section: 3)]
        browser.collectionView(browser.collection, didSelectItemsAt: browser.collection.selectionIndexPaths)
        #expect(browser.selected.map(\.id) == [entries[1].id])
        browser.display(Array(entries.reversed()), directory: fixture.root)
        #expect(browser.selected.map(\.id) == [entries[1].id])
        browser.iconGrouping = .none
        #expect(browser.collection.selectionIndexPaths == [IndexPath(item: 3, section: 0)])
        browser.display([], directory: fixture.root)
        browser.iconGrouping = .tags
        #expect(browser.numberOfSections(in: browser.collection) == 0)
        #expect(browser.selected.isEmpty)
    }
}
}
