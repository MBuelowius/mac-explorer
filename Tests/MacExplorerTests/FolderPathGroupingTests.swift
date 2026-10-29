import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

// UNRUN: the manager owns build, test, and native UI execution for this slice.
@MainActor
private struct FolderPathGroupingFixture {
    let root: URL

    init() throws {
        root = try AppKitWindowTests.temporaryRoot("FolderPathGrouping-\(UUID().uuidString)")
    }

    func entries() throws -> [FileEntry] {
        let paths = ["one/Shared/beta10.txt", "two/Shared/alpha.txt", "one/Shared/beta2.txt", "two/Shared/Folder", "one/Shared/Package.app"]
        return try paths.enumerated().map { index, path in
            let directory = index >= 3
            let url = root.appendingPathComponent(path, isDirectory: directory)
            try FileManager.default.createDirectory(at: directory ? url : url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !directory { try Data(repeating: 65, count: index + 1).write(to: url) }
            return try FileEntry(url: url)
        }
    }

    func cleanup() throws { try FileManager.default.removeItem(at: root) }
}

@MainActor
private func withFolderPathGroupingWindow(saved: SavedTab, _ body: @MainActor (ExplorerWindow, UserDefaults) async throws -> Void) async throws {
    let application = NSApplication.shared
    let previousDelegate = application.delegate
    let previousAppearance = application.appearance
    let previousTabs = UserDefaults.standard.object(forKey: "tabs")
    let suite = "FolderPathGrouping-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.set(true, forKey: "rememberFolderLayout")
    let delegate = ExplorerApp()
    application.delegate = delegate
    let controller = ExplorerWindow(saved: saved, layoutDefaults: defaults)
    defer {
        defer { withExtendedLifetime(delegate) {} }
        controller.showHome()
        controller.companion?.stop()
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
        defer { pane.changed = changed; pane.reportError = failed; continuation.finish() }
        pane.changed = { changed?(); continuation.yield(()); continuation.finish() }
        pane.reportError = { continuation.finish(throwing: $0) }
        for try await _ in listings { break }
        try Task.checkCancellation()
        _ = try #require(pane.location)
        pane.stop()
    }
    try await body(controller, defaults)
}

@MainActor
private func folderPathGroupingPopup(in view: NSView, label: String) -> NSPopUpButton? {
    if let popup = view as? NSPopUpButton, popup.accessibilityLabel() == label { return popup }
    for child in view.subviews {
        if let popup = folderPathGroupingPopup(in: child, label: label) { return popup }
    }
    return nil
}

@MainActor
private func selectFolderPathGroupingValue(_ raw: String, in popup: NSPopUpButton) throws {
    popup.selectItem(at: try #require(popup.itemArray.firstIndex { $0.representedObject as? String == raw }))
    #expect(NSApp.sendAction(try #require(popup.action), to: popup.target, from: popup))
}

extension AppKitWindowTests {
@Suite("Native Folder Path grouping (UNRUN)", .timeLimit(.minutes(1))) @MainActor
struct FolderPathGroupingTests {
    @Test(arguments: [FileBrowser.ViewMode.icons, .list, .tiles])
    func regroupingKeepsSelectionItemOrderDragIndexesAndFocus(_ mode: FileBrowser.ViewMode) throws {
        _ = NSApplication.shared
        let fixture = try FolderPathGroupingFixture(); defer { try? fixture.cleanup() }
        let entries = try fixture.entries()
        let browser = FileBrowser()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = browser
        defer { window.close() }
        browser.viewMode = mode
        browser.display(entries, directory: fixture.root)
        browser.select(urls: [entries[1].url, entries[2].url])
        #expect(window.makeFirstResponder(browser.collection))
        var selectionChanges = 0, viewModeChanges = 0
        browser.selectionChanged = { _ in selectionChanges += 1 }
        browser.viewModeChanged = { _ in viewModeChanges += 1 }
        browser.iconGrouping = .folderPath
        let layout = try #require(browser.collection.collectionViewLayout as? NSCollectionViewFlowLayout)
        for direction in FileGroupDirection.allCases {
            browser.groupDirection = direction
            let sections = direction == .ascending ? [[0, 2, 4], [1, 3]] : [[1, 3], [0, 2, 4]]
            #expect(browser.numberOfSections(in: browser.collection) == 2)
            #expect(layout.headerReferenceSize.height == 48)
            var selected = Set<IndexPath>()
            for (section, indexes) in sections.enumerated() {
                #expect(browser.collectionView(browser.collection, numberOfItemsInSection: section) == indexes.count)
                let header = try #require(browser.collectionView(browser.collection, viewForSupplementaryElementOfKind: NSCollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: section)) as? FileGroupHeader)
                let parent = entries[indexes[0]].url.deletingLastPathComponent().path
                #expect(header.label.stringValue == "Shared")
                #expect(header.subtitleLabel.stringValue == parent && !header.subtitleLabel.isHidden)
                #expect(header.countLabel.stringValue == "\(indexes.count) items")
                #expect(header.accessibilityLabel() == "Shared, \(parent), \(indexes.count) items")
                #expect(header.toolTip == header.accessibilityLabel())
                for (item, index) in indexes.enumerated() {
                    let path = IndexPath(item: item, section: section)
                    let writer = browser.collectionView(browser.collection, pasteboardWriterForItemAt: path) as? NSURL
                    #expect(writer as URL? == entries[index].url)
                    if [1, 2].contains(index) { selected.insert(path) }
                }
            }
            #expect(browser.collection.selectionIndexPaths == selected)
            #expect(Set(browser.selected.map(\.id)) == Set([entries[1].id, entries[2].id]))
            #expect(browser.entries == entries && browser.viewMode == mode)
            #expect(window.firstResponder === browser.collection)
        }
        #expect(selectionChanges == 0 && viewModeChanges == 0)
        #expect(browser.collectionView(browser.collection, pasteboardWriterForItemAt: IndexPath(item: 0, section: 9)) == nil)
        #expect(browser.collectionView(browser.collection, pasteboardWriterForItemAt: IndexPath(item: 9, section: 0)) == nil)

        browser.collection.selectionIndexPaths = [IndexPath(item: 1, section: 0)]
        browser.collectionView(browser.collection, didSelectItemsAt: browser.collection.selectionIndexPaths)
        #expect(browser.selected.map(\.id) == [entries[3].id])
        browser.iconGrouping = .none
        #expect(browser.collection.selectionIndexPaths == [IndexPath(item: 3, section: 0)])
        #expect(layout.headerReferenceSize == .zero)
        browser.iconGrouping = .folderPath
        #expect(browser.collection.selectionIndexPaths == [IndexPath(item: 1, section: 0)])
        #expect(browser.entries == entries && browser.viewMode == mode && viewModeChanges == 0)
        browser.display([], directory: fixture.root)
        #expect(browser.numberOfSections(in: browser.collection) == 0 && browser.selected.isEmpty)
    }

    @Test func pathHeadersFitNarrowBoundsAndReuseTheOriginalSingleLineLayout() throws {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 160), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try #require(window.contentView)
        let header = FileGroupHeader(frame: .zero)
        content.addSubview(header)
        let title = "Shared 東京 e\u{301} " + String(repeating: "long folder name ", count: 12)
        let firstPath = "/Users/one/" + title, secondPath = "/Users/two/" + title
        for path in [firstPath, secondPath, "/"] {
            for width in [160.0, 320.0, 700.0] {
                header.frame = NSRect(x: 0, y: 0, width: width, height: 48)
                header.configure(title: path == "/" ? "/" : title, count: 12345, subtitle: path)
                header.layoutSubtreeIfNeeded()
                #expect(header.isAccessibilityElement())
                #expect(header.accessibilityLabel()?.contains(path) == true)
                #expect(header.accessibilityLabel()?.hasSuffix("12345 items") == true)
                #expect(header.toolTip == header.accessibilityLabel())
                #expect(header.subtitleLabel.stringValue == path && !header.subtitleLabel.isHidden)
                #expect(header.subtitleLabel.lineBreakMode == .byTruncatingMiddle)
                for label in [header.label, header.subtitleLabel, header.countLabel] {
                    #expect(header.bounds.contains(label.frame))
                    #expect(label.frame.width > 0 && label.frame.height > 0)
                }
                #expect(!header.label.frame.intersects(header.countLabel.frame))
                #expect(!header.label.frame.intersects(header.subtitleLabel.frame))
            }
        }
        header.configure(title: "Shared", count: 1, subtitle: firstPath)
        let firstAccessibility = header.accessibilityLabel()
        header.configure(title: "Shared", count: 1, subtitle: secondPath)
        #expect(header.accessibilityLabel() != firstAccessibility)
        #expect(header.accessibilityLabel() == "Shared, \(secondPath), 1 item")
        header.frame = NSRect(x: 0, y: 0, width: 320, height: 32)
        header.configure(title: "Work", count: 2)
        header.layoutSubtreeIfNeeded()
        #expect(header.subtitleLabel.isHidden && header.subtitleLabel.stringValue.isEmpty)
        #expect(header.accessibilityLabel() == "Work, 2 items" && header.toolTip == "Work, 2 items")
        #expect(abs(header.label.frame.midY - header.bounds.midY) < 0.5)
        #expect(header.bounds.contains(header.label.frame) && header.bounds.contains(header.countLabel.frame))
        #expect(header.label.font == NSFont.systemFont(ofSize: 13, weight: .semibold))
        #expect(header.countLabel.font == NSFont.systemFont(ofSize: 12))
    }

    @Test func existingGroupHeadersKeepTheirHeightAfterFolderPathGrouping() throws {
        _ = NSApplication.shared
        let fixture = try FolderPathGroupingFixture(); defer { try? fixture.cleanup() }
        let browser = FileBrowser()
        browser.loadViewIfNeeded()
        browser.viewMode = .list
        browser.display(try fixture.entries(), directory: fixture.root)
        let layout = try #require(browser.collection.collectionViewLayout as? NSCollectionViewFlowLayout)
        for grouping in [FileGrouping.kind, .dateModified, .name, .size, .dateCreated, .tags] {
            browser.iconGrouping = .folderPath
            #expect(layout.headerReferenceSize.height == 48)
            browser.iconGrouping = grouping
            #expect(layout.headerReferenceSize.height == 32)
            let header = try #require(browser.collectionView(browser.collection, viewForSupplementaryElementOfKind: NSCollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: 0)) as? FileGroupHeader)
            #expect(header.subtitleLabel.isHidden && header.subtitleLabel.stringValue.isEmpty)
            #expect(header.accessibilityLabel() == "\(header.label.stringValue), \(header.countLabel.stringValue)")
        }
    }

    @Test func menuPickerAndDefaultSettingsExposeFolderPathForSingleFolders() async throws {
        let fixture = try FolderPathGroupingFixture(); defer { try? fixture.cleanup() }
        let saved = SavedTab(path: nil, options: BrowseOptions(), icons: true, companionPath: fixture.root.path,
                             iconGrouping: "kind", companionIconGrouping: "kind", groupDirection: "ascending",
                             companionGroupDirection: "descending", groupDateUnit: "day", companionGroupDateUnit: "month")
        try await withFolderPathGroupingWindow(saved: saved) { controller, defaults in
            let primary = fixture.root.appendingPathComponent("Primary", isDirectory: true)
            try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
            controller.history.visit(primary)
            let pane = try #require(controller.companion)
            controller.browser.viewMode = .tiles
            pane.browser.viewMode = .list
            controller.options.sort = .modified
            pane.options.sort = .size
            let primaryOptions = controller.options, secondaryOptions = pane.options
            let menu = fileGroupingMenu(target: controller)
            let folderPath = try #require(menu.items.first { $0.representedObject as? String == "folderPath" })
            #expect(folderPath.title == "Folder Path" && folderPath.target === controller && folderPath.submenu == nil)
            for secondary in [false, true] {
                controller.secondaryIsActive = secondary
                let active = controller.commandBrowser, inactive = secondary ? controller.browser : pane.browser
                let untouched = inactive.iconGrouping, direction = active.groupDirection, unit = active.groupDateUnit
                let mode = active.viewMode
                #expect(controller.validateMenuItem(folderPath))
                menu.performActionForItem(at: menu.index(of: folderPath))
                #expect(active.iconGrouping == .folderPath && inactive.iconGrouping == untouched)
                #expect(controller.validateMenuItem(folderPath) && folderPath.state == .on)
                #expect(active.groupDirection == direction && active.groupDateUnit == unit && active.viewMode == mode)
                let picker = controller.makeLayoutPicker()
                picker.loadViewIfNeeded()
                let grouping = try #require(folderPathGroupingPopup(in: picker.view, label: "Group by"))
                let dateUnit = try #require(folderPathGroupingPopup(in: picker.view, label: "Date unit"))
                #expect(grouping.itemArray.compactMap { $0.representedObject as? String } == FileGrouping.allCases.map(\.rawValue))
                #expect(grouping.selectedItem?.representedObject as? String == "folderPath" && !dateUnit.isEnabled)
                try selectFolderPathGroupingValue("kind", in: grouping)
                try selectFolderPathGroupingValue("folderPath", in: grouping)
                #expect(active.iconGrouping == .folderPath && inactive.iconGrouping == untouched)
                let path = secondary ? fixture.root.path : primary.path
                let stored = try #require(defaults.dictionary(forKey: "folderLayouts")?[path] as? [String: Any])
                #expect(stored["group"] as? String == "folderPath")
                #expect(stored["groupDirection"] as? String == direction.rawValue && stored["groupDateUnit"] as? String == unit.rawValue)
            }
            #expect(controller.options == primaryOptions && pane.options == secondaryOptions)
            controller.secondaryIsActive = false
            controller.browser.viewMode = .details
            let picker = controller.makeLayoutPicker()
            picker.loadViewIfNeeded()
            let choice = try #require(folderPathGroupingPopup(in: picker.view, label: "Group by"))
            try selectFolderPathGroupingValue("folderPath", in: choice)
            #expect(controller.browser.viewMode == .icons && controller.browser.iconGrouping == .folderPath)
            #expect(controller.options == primaryOptions && pane.options == secondaryOptions)
            let settings = ExplorerSettings(defaults: defaults, terminalApps: [], currentFolder: { nil }) { _, _ in }
            settings.window?.isReleasedWhenClosed = false
            defer { settings.close() }
            let content = try #require(settings.window?.contentView)
            let tabs = try #require(content.subviews.compactMap { $0 as? NSTabView }.first)
            let layout = try #require(tabs.tabViewItems.first { $0.identifier as? String == "Layout" }?.view)
            let grouping = try #require(folderPathGroupingPopup(in: layout, label: "Group by:"))
            let dateUnit = try #require(folderPathGroupingPopup(in: layout, label: "Date unit:"))
            try selectFolderPathGroupingValue("folderPath", in: grouping)
            #expect(defaults.string(forKey: "defaultIconGrouping") == "folderPath" && !dateUnit.isEnabled)
            #expect(settings.values.grouping(for: nil) == .folderPath)
        }
    }

    @Test func folderAndSessionPersistencePreserveDirectionDateUnitAndOtherMetadata() async throws {
        let fixture = try FolderPathGroupingFixture(); defer { try? fixture.cleanup() }
        let saved = SavedTab(path: nil, options: BrowseOptions(), icons: true, companionPath: fixture.root.path,
                             iconGrouping: "folderPath", companionIconGrouping: "tags", groupDirection: "descending",
                             companionGroupDirection: "ascending", groupDateUnit: "month", companionGroupDateUnit: "day")
        let restored = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(saved))
        try await withFolderPathGroupingWindow(saved: restored) { controller, defaults in
            #expect(controller.browser.iconGrouping == .folderPath && controller.browser.groupDirection == .descending)
            #expect(controller.browser.groupDateUnit == .month)
            let pane = try #require(controller.companion)
            #expect(pane.browser.iconGrouping == .tags && pane.browser.groupDateUnit == .day && pane.browser.groupDirection == .ascending)
            let primary = fixture.root.appendingPathComponent("Primary", isDirectory: true)
            try FileManager.default.createDirectory(at: primary, withIntermediateDirectories: false)
            controller.history.visit(primary)
            defaults.set([primary.path: ["group": "kind", "sort": "size", "ascending": false],
                          fixture.root.path: ["group": "tags", "groupDateUnit": "day"]], forKey: "folderLayouts")
            let values = ExplorerSettingsValues(defaults: defaults)
            values.saveGrouping(from: controller.browser, folder: primary)
            #expect(values.grouping(for: primary) == .folderPath && values.groupDirection(for: primary) == .descending)
            #expect(values.groupDateUnit(for: primary) == .month && values.grouping(for: fixture.root) == .tags)
            let stored = try #require(defaults.dictionary(forKey: "folderLayouts")?[primary.path] as? [String: Any])
            #expect(stored["sort"] as? String == "size" && stored["ascending"] as? Bool == false)
            let roundTrip = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(controller.saved))
            #expect(roundTrip.iconGrouping == "folderPath" && roundTrip.groupDirection == "descending" && roundTrip.groupDateUnit == "month")
            #expect(roundTrip.companionIconGrouping == "tags" && roundTrip.companionGroupDateUnit == "day")
            defaults.set("folderPath", forKey: "defaultIconGrouping")
            defaults.set(false, forKey: "rememberFolderLayout")
            #expect(values.grouping(for: fixture.root) == .folderPath && values.groupDirection(for: nil) == .ascending)
            #expect(FileGrouping.folderPath.title == "Folder Path" && !FileGrouping.folderPath.isDate)
        }
    }
}
}
