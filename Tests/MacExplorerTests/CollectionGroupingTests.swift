import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

private struct GroupingFixture {
    let root: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("CollectionGrouping-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }
    func file(_ name: String, bytes: Int = 1) throws -> FileEntry {
        let url = root.appendingPathComponent(name)
        try Data(repeating: 65, count: bytes).write(to: url)
        return try FileEntry(url: url)
    }
    func cleanup() throws { try FileManager.default.removeItem(at: root) }
}

@MainActor
private func withGroupingWindow(saved: SavedTab? = nil, _ body: (ExplorerWindow, UserDefaults) throws -> Void) throws {
    let application = NSApplication.shared
    let previousDelegate = application.delegate
    let previousTabs = UserDefaults.standard.object(forKey: "tabs")
    let suite = "CollectionGrouping-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.set(true, forKey: "rememberFolderLayout")
    let delegate = ExplorerApp()
    application.delegate = delegate
    let controller = ExplorerWindow(saved: saved, layoutDefaults: defaults)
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
    try body(controller, defaults)
}

@MainActor
private func groupingPopup(in view: NSView, label: String) -> NSPopUpButton? {
    if let popup = view as? NSPopUpButton, popup.accessibilityLabel() == label { return popup }
    for child in view.subviews {
        if let popup = groupingPopup(in: child, label: label) { return popup }
    }
    return nil
}

@MainActor
private func groupingLayoutButton(in view: NSView, mode: String) -> NSButton? {
    if let button = view as? NSButton, button.identifier?.rawValue == mode { return button }
    for child in view.subviews {
        if let button = groupingLayoutButton(in: child, mode: mode) { return button }
    }
    return nil
}

extension AppKitWindowTests {
@Suite(.serialized) @MainActor
struct CollectionGroupingTests {
    @Test func companionLayoutControlTracksExternalChangesAndInitialState() throws {
        try withGroupingWindow { _, _ in
            let pane = CompanionPane()
            pane.browser.viewMode = .tiles
            pane.loadViewIfNeeded()
            let popup = try #require(groupingPopup(in: pane.view, label: "Second pane layout"))
            #expect(popup.selectedItem?.representedObject as? String == "tiles")
            pane.browser.viewMode = .icons
            #expect(popup.selectedItem?.representedObject as? String == "icons")
            pane.browser.viewMode = .list
            #expect(popup.selectedItem?.representedObject as? String == "list")
            popup.selectItem(withTitle: "Details")
            NSApp.sendAction(try #require(popup.action), to: popup.target, from: popup)
            #expect(pane.browser.viewMode == .details)
        }
    }

    @Test func pickerReflectsTheActualLayoutAfterGroupingChangesIt() throws {
        try withGroupingWindow { controller, _ in
            controller.browser.viewMode = .details
            let picker = controller.makeLayoutPicker()
            picker.loadViewIfNeeded()
            let details = try #require(groupingLayoutButton(in: picker.view, mode: "details"))
            let icons = try #require(groupingLayoutButton(in: picker.view, mode: "icons"))
            let list = try #require(groupingLayoutButton(in: picker.view, mode: "list"))
            let popup = try #require(groupingPopup(in: picker.view, label: "Group by"))
            #expect(details.state == .on)
            popup.selectItem(at: 3)
            NSApp.sendAction(try #require(popup.action), to: popup.target, from: popup)
            #expect(controller.browser.viewMode == .icons)
            #expect(details.state == .off)
            #expect(icons.state == .on)
            list.performClick(nil)
            popup.selectItem(at: 4)
            NSApp.sendAction(try #require(popup.action), to: popup.target, from: popup)
            #expect(controller.browser.viewMode == .list)
            #expect(list.state == .on)
            #expect(icons.state == .off)
        }
    }

    @Test(arguments: [FileBrowser.ViewMode.icons, .list, .tiles])
    func sectionsHeadersAndSelectionFollowTheEntries(_ mode: FileBrowser.ViewMode) throws {
        _ = NSApplication.shared
        let fixture = try GroupingFixture(); defer { try? fixture.cleanup() }
        let entries = try [fixture.file("Beta.txt", bytes: 16_001), fixture.file("Alpha10.txt"), fixture.file("Alpha2.txt")]
        let browser = FileBrowser()
        browser.loadViewIfNeeded()
        browser.view.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        browser.collection.frame = NSRect(x: 0, y: 0, width: 640, height: 440)
        browser.viewMode = mode
        browser.display(entries, directory: fixture.root)
        browser.select(urls: [entries[1].url])
        var selectionChanges = 0
        browser.selectionChanged = { _ in selectionChanges += 1 }
        browser.iconGrouping = .name
        #expect(browser.viewMode == mode)
        #expect(browser.preferredFirstResponder === browser.collection)
        #expect(browser.numberOfSections(in: browser.collection) == 2)
        #expect(browser.collectionView(browser.collection, numberOfItemsInSection: 0) == 2)
        #expect(browser.collectionView(browser.collection, numberOfItemsInSection: 1) == 1)
        let header = try #require(browser.collectionView(browser.collection, viewForSupplementaryElementOfKind: NSCollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: 0)) as? FileGroupHeader)
        #expect(header.label.stringValue == "A")
        #expect(header.countLabel.stringValue == "2 items")
        #expect(header.accessibilityLabel() == "A, 2 items")
        #expect(header.isAccessibilityElement())
        #expect(browser.selected.map(\.id) == [entries[1].id])
        #expect(browser.collection.selectionIndexPaths == [IndexPath(item: 0, section: 0)])
        #expect(selectionChanges == 0)
        let writer = browser.collectionView(browser.collection, pasteboardWriterForItemAt: IndexPath(item: 1, section: 0)) as? NSURL
        #expect(writer as URL? == entries[2].url)
        browser.iconGrouping = .size
        #expect(browser.selected.map(\.id) == [entries[1].id])
        #expect(browser.collection.selectionIndexPaths == [IndexPath(item: 0, section: 0)])
        browser.collection.selectionIndexPaths = [IndexPath(item: 0, section: 1)]
        browser.collectionView(browser.collection, didSelectItemsAt: [IndexPath(item: 0, section: 1)])
        #expect(browser.selected.map(\.id) == [entries[0].id])
        browser.display(Array(entries.reversed()), directory: fixture.root)
        #expect(browser.selected.map(\.id) == [entries[0].id])
        browser.iconGrouping = .none
        #expect(browser.collection.selectionIndexPaths == [IndexPath(item: 2, section: 0)])
        let layout = try #require(browser.collection.collectionViewLayout as? NSCollectionViewFlowLayout)
        #expect(layout.headerReferenceSize == .zero)
        if mode == .list {
            let size = browser.collectionView(browser.collection, layout: layout, sizeForItemAt: IndexPath(item: 0, section: 0))
            #expect(size.width == browser.collection.bounds.width)
            #expect(size.height == browser.table.rowHeight)
        }
        browser.display([], directory: fixture.root)
        for grouping in FileBrowser.IconGrouping.allCases {
            browser.iconGrouping = grouping
            #expect(browser.numberOfSections(in: browser.collection) == 0)
            #expect(browser.selected.isEmpty)
        }
        header.configure(title: "B", count: 1)
        #expect(header.countLabel.stringValue == "1 item")
    }

    @Test func menuAndPickerDispatchOnlyToTheActivePane() throws {
        let fixture = try GroupingFixture(); defer { try? fixture.cleanup() }
        try withGroupingWindow { controller, defaults in
            controller.history.visit(fixture.root)
            controller.browser.viewMode = .tiles
            controller.browser.iconGrouping = .kind
            let secondary = CompanionPane()
            secondary.browser.viewMode = .list
            secondary.browser.iconGrouping = .dateModified
            controller.companion = secondary
            let menu = fileGroupingMenu(target: controller)
            let fields = menu.items.filter { $0.action == #selector(ExplorerWindow.changeIconGrouping(_:)) }
            #expect(fields.map(\.title) == ["None", "Kind", "Date Modified", "Name", "Size", "Date Created", "Tag", "Folder Path"])
            #expect(fields.compactMap { $0.representedObject as? String } == ["none", "kind", "dateModified", "name", "size", "dateCreated", "tags", "folderPath"])
            let name = try #require(menu.items.first { $0.representedObject as? String == "name" })
            menu.performActionForItem(at: menu.index(of: name))
            #expect(controller.browser.iconGrouping == .name)
            #expect(controller.browser.viewMode == .tiles)
            #expect(secondary.browser.iconGrouping == .dateModified)
            #expect(controller.validateMenuItem(name))
            #expect(name.state == .on)
            let saved = try #require(defaults.dictionary(forKey: "folderLayouts")?[fixture.root.path] as? [String: Any])
            #expect(saved["group"] as? String == "name")
            #expect(saved["view"] as? String == "tiles")
            controller.secondaryIsActive = true
            let picker = controller.makeLayoutPicker()
            picker.loadViewIfNeeded()
            let popup = try #require(groupingPopup(in: picker.view, label: "Group by"))
            #expect(popup.itemTitles == fields.map(\.title))
            #expect(popup.selectedItem?.representedObject as? String == "dateModified")
            popup.selectItem(at: 4)
            NSApp.sendAction(try #require(popup.action), to: popup.target, from: popup)
            #expect(secondary.browser.iconGrouping == .size)
            #expect(secondary.browser.viewMode == .list)
            #expect(controller.browser.iconGrouping == .name)
            let size = try #require(fields.first { $0.representedObject as? String == "size" })
            _ = controller.validateMenuItem(size)
            #expect(size.state == .on)
            _ = controller.validateMenuItem(name)
            #expect(name.state == .off)
            let invalid = NSMenuItem(title: "Unknown", action: #selector(ExplorerWindow.changeIconGrouping(_:)), keyEquivalent: "")
            invalid.representedObject = "unknown"
            invalid.tag = Int.max
            #expect(!controller.validateMenuItem(invalid))
            controller.changeIconGrouping(invalid)
            #expect(secondary.browser.iconGrouping == .size)
            invalid.representedObject = nil
            #expect(!controller.validateMenuItem(invalid))
            controller.changeIconGrouping(invalid)
            #expect(secondary.browser.iconGrouping == .size)
        }
    }

    @Test func settingsAndFolderPreferencesKeepNewAndLegacyRawValues() throws {
        let fixture = try GroupingFixture(); defer { try? fixture.cleanup() }
        try withGroupingWindow { controller, defaults in
            let previousAppearance = NSApp.appearance
            defer { NSApp.appearance = previousAppearance }
            var changes: [String] = []
            let settings = ExplorerSettings(defaults: defaults, terminalApps: [], currentFolder: { nil }) { _, key in changes.append(key) }
            defer { settings.close() }
            let content = try #require(settings.window?.contentView)
            let tabs = try #require(content.subviews.compactMap { $0 as? NSTabView }.first)
            let layout = try #require(tabs.tabViewItems.first { $0.identifier as? String == "Layout" }?.view)
            let popup = try #require(groupingPopup(in: layout, label: "Group by:"))
            #expect(popup.itemTitles == fileGroupingMenu(target: controller).items.filter { $0.action == #selector(ExplorerWindow.changeIconGrouping(_:)) }.map(\.title))
            let values = ExplorerSettingsValues(defaults: defaults)
            #expect(values.grouping(for: fixture.root) == .none)
            for (index, raw) in ["none", "kind", "dateModified", "name", "size"].enumerated() {
                popup.selectItem(at: index)
                NSApp.sendAction(try #require(popup.action), to: popup.target, from: popup)
                #expect(defaults.string(forKey: "defaultIconGrouping") == raw)
                #expect(values.grouping(for: fixture.root).rawValue == raw)
            }
            #expect(changes == Array(repeating: "defaultIconGrouping", count: 5))
            defaults.set([fixture.root.path: ["view": "list", "group": "kind", "sort": "modified", "ascending": false]], forKey: "folderLayouts")
            #expect(values.grouping(for: fixture.root) == .kind)
            let pane = FileBrowser()
            pane.viewMode = .list
            pane.iconGrouping = .name
            values.saveGrouping(from: pane, folder: fixture.root)
            let stored = try #require(defaults.dictionary(forKey: "folderLayouts")?[fixture.root.path] as? [String: Any])
            #expect(stored["group"] as? String == "name")
            #expect(stored["sort"] as? String == "modified")
            #expect(stored["ascending"] as? Bool == false)
            #expect(values.grouping(for: fixture.root) == .name)
            defaults.set(false, forKey: "rememberFolderLayout")
            #expect(values.grouping(for: fixture.root) == .size)
            defaults.set("unknown", forKey: "defaultIconGrouping")
            #expect(values.grouping(for: fixture.root) == .none)
            defaults.removeObject(forKey: "defaultIconGrouping")
            #expect(values.grouping(for: fixture.root, fallback: .dateModified) == .dateModified)
        }
    }

    @Test func companionGroupingRestoresAndSavesIndependently() throws {
        let fixture = try GroupingFixture(); defer { try? fixture.cleanup() }
        let saved = SavedTab(path: nil, options: BrowseOptions(), icons: true, companionPath: fixture.root.path, viewMode: "icons", iconGrouping: "name", companionViewMode: "list", companionIconGrouping: "size")
        let decoded = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(saved))
        try withGroupingWindow(saved: decoded) { controller, defaults in
            let pane = try #require(controller.companion)
            #expect(controller.browser.iconGrouping == .name)
            #expect(pane.browser.iconGrouping == .size)
            #expect(pane.browser.viewMode == .list)
            #expect(controller.saved.iconGrouping == "name")
            #expect(controller.saved.companionIconGrouping == "size")
            defaults.set([fixture.root.path: ["group": "kind"]], forKey: "folderLayouts")
            pane.restoreGrouping?(fixture.root)
            #expect(pane.browser.iconGrouping == .size)
            let other = fixture.root.appendingPathComponent("Other")
            defaults.set([other.path: ["group": "dateModified"]], forKey: "folderLayouts")
            pane.restoreGrouping?(other)
            #expect(pane.browser.iconGrouping == .dateModified)
            #expect(controller.browser.iconGrouping == .name)
            #expect(controller.saved.companionIconGrouping == "dateModified")
        }
        let legacy = SavedTab(path: nil, options: BrowseOptions(), icons: false, companionPath: fixture.root.path, iconGrouping: "kind")
        try withGroupingWindow(saved: legacy) { controller, _ in
            #expect(controller.browser.iconGrouping == .kind)
            #expect(controller.companion?.browser.iconGrouping == FileGrouping.none)
        }
    }
}
}
