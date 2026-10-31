import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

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

    func ambiguousParentEntries() throws -> [FileEntry] {
        let prefix = String(repeating: "common-prefix-東京-e\u{301}/", count: 5)
        let suffix = String(repeating: "common-suffix-continuing-path/", count: 5) + "Shared"
        return try ["middle-ancestor-one", "middle-ancestor-two"].map { ancestor in
            let parent = root.appendingPathComponent(prefix + ancestor + "/" + suffix, isDirectory: true)
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            let url = parent.appendingPathComponent("file.txt")
            try Data([65]).write(to: url)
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

@MainActor
private func expectCompleteFolderPathText(in header: FileGroupHeader) throws {
    header.layoutSubtreeIfNeeded()
    #expect(header.subtitleLabel.lineBreakMode == .byCharWrapping)
    #expect(!header.subtitleLabel.usesSingleLineMode && header.subtitleLabel.maximumNumberOfLines == 0)
    #expect(header.subtitleLabel.cell!.wraps)
    #expect(!header.subtitleLabel.cell!.truncatesLastVisibleLine)
    #expect(header.label.lineBreakMode == .byCharWrapping && !header.label.usesSingleLineMode)
    #expect(header.label.maximumNumberOfLines == 0 && !header.label.cell!.truncatesLastVisibleLine)
    for field in [header.label, header.countLabel, header.subtitleLabel] {
        #expect(header.bounds.contains(field.frame))
        #expect(field.frame.width > 0 && field.frame.height > 0)
        let drawing = try #require(field.cell).drawingRect(forBounds: field.bounds)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byCharWrapping
        let text = NSTextStorage(string: field.stringValue, attributes: [
            .font: try #require(field.font), .paragraphStyle: paragraph
        ])
        let manager = NSLayoutManager()
        let container = NSTextContainer(containerSize: drawing.size)
        container.lineFragmentPadding = 0
        container.lineBreakMode = .byCharWrapping
        manager.addTextContainer(container)
        text.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        let glyphs = manager.glyphRange(for: container)
        #expect(glyphs == NSRange(location: 0, length: manager.numberOfGlyphs))
        #expect(manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil) == NSRange(location: 0, length: text.length))
        #expect(manager.usedRect(for: container).maxY <= drawing.height + 0.5)
        manager.enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, range, _ in
            #expect(used.maxX <= drawing.width + 0.5)
            #expect(manager.truncatedGlyphRange(inLineFragmentForGlyphAt: range.location).location == NSNotFound)
        }
        #expect(!field.stringValue.contains("…"))
    }
    #expect(!header.label.frame.intersects(header.countLabel.frame))
    #expect(!header.label.frame.intersects(header.subtitleLabel.frame))
    #expect(!header.countLabel.frame.intersects(header.subtitleLabel.frame))
}

extension AppKitWindowTests {
@Suite("Native Folder Path grouping", .timeLimit(.minutes(1))) @MainActor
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
            #expect(browser.collectionView(browser.collection, layout: layout, referenceSizeForHeaderInSection: 0).height >= 48)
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

    @Test func pathHeadersWrapDistinctMiddleAncestorsAndReuseTheOriginalSingleLineLayout() throws {
        _ = NSApplication.shared
        let fixture = try FolderPathGroupingFixture(); defer { try? fixture.cleanup() }
        let groups = FileGrouping.folderPath.sections(in: try fixture.ambiguousParentEntries())
        #expect(groups.count == 2 && groups.allSatisfy { $0.title == "Shared" && $0.indexes.count == 1 })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 1800), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let content = try #require(window.contentView)
        let header = FileGroupHeader(frame: .zero)
        content.addSubview(header)
        for fontSize in [11.0, 15.0] {
            header.subtitleLabel.font = .systemFont(ofSize: fontSize)
            for group in groups {
                let path = try #require(group.subtitle)
                header.configure(title: group.title, count: group.indexes.count, subtitle: path)
                let narrowHeight = header.requiredHeight(forWidth: 160)
                #expect(narrowHeight > header.requiredHeight(forWidth: 700))
                for width in [160.0, 320.0, 700.0, 240.0, 160.0] {
                    header.configure(title: group.title, count: group.indexes.count, subtitle: path)
                    let height = header.requiredHeight(forWidth: width)
                    header.frame = NSRect(x: 0, y: 0, width: width, height: height)
                    try expectCompleteFolderPathText(in: header)
                    #expect(header.window === window && header.visibleRect.contains(header.subtitleLabel.frame))
                    #expect(header.isAccessibilityElement())
                    #expect(header.accessibilityLabel() == "Shared, \(path), 1 item")
                    #expect(header.toolTip == header.accessibilityLabel())

                    header.configure(title: "Work", count: 2)
                    #expect(header.requiredHeight(forWidth: width) == 32)
                    header.frame.size.height = 32
                    header.layoutSubtreeIfNeeded()
                    #expect(header.subtitleLabel.isHidden && header.subtitleLabel.stringValue.isEmpty)
                    #expect(header.label.lineBreakMode == .byTruncatingTail && header.label.usesSingleLineMode)
                    #expect(header.accessibilityLabel() == "Work, 2 items" && header.toolTip == "Work, 2 items")
                    #expect(abs(header.label.frame.midY - header.bounds.midY) < 0.5)
                    #expect(header.bounds.contains(header.label.frame) && header.bounds.contains(header.countLabel.frame))

                    header.configure(title: group.title, count: group.indexes.count, subtitle: path)
                    #expect(header.requiredHeight(forWidth: width) == height)
                    header.frame.size.height = height
                    try expectCompleteFolderPathText(in: header)
                }
            }
        }
        let longTitle = "Shared 東京 e\u{301} " + String(repeating: "long folder name ", count: 3)
        header.configure(title: longTitle, count: 12345, subtitle: "/" + longTitle)
        header.frame = NSRect(x: 0, y: 0, width: 160, height: header.requiredHeight(forWidth: 160))
        try expectCompleteFolderPathText(in: header)
        header.configure(title: "/", count: 1, subtitle: "/")
        header.frame.size.height = header.requiredHeight(forWidth: 160)
        try expectCompleteFolderPathText(in: header)
        #expect(header.label.font == NSFont.systemFont(ofSize: 13, weight: .semibold))
        #expect(header.countLabel.font == NSFont.systemFont(ofSize: 12))
    }

    @Test(arguments: [FileBrowser.ViewMode.icons, .list, .tiles])
    func collectionPathHeadersRemeasureAtPaneWidthWithoutRegrouping(_ mode: FileBrowser.ViewMode) throws {
        _ = NSApplication.shared
        let fixture = try FolderPathGroupingFixture(); defer { try? fixture.cleanup() }
        let entries = try fixture.ambiguousParentEntries()
        let browser = FileBrowser()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 720, height: 1400), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = browser
        defer { window.close() }
        browser.viewMode = mode
        browser.display(entries, directory: fixture.root)
        browser.iconGrouping = .folderPath
        browser.select(urls: [entries[1].url])
        var selectionChanges = 0
        browser.selectionChanged = { _ in selectionChanges += 1 }
        let layout = try #require(browser.collection.collectionViewLayout as? NSCollectionViewFlowLayout)
        let groups = FileGrouping.folderPath.sections(in: entries)
        let sizingHeader = FileGroupHeader(frame: .zero)
        var heights: [CGFloat: CGFloat] = [:]
        for width in [720.0, 360.0, 480.0, 720.0] {
            window.setContentSize(NSSize(width: width, height: 1400))
            try #require(window.contentView).layoutSubtreeIfNeeded()
            browser.collection.layoutSubtreeIfNeeded()
            #expect(abs(browser.collection.bounds.width - width) < 0.5)
            for (section, group) in groups.enumerated() {
                let index = IndexPath(item: 0, section: section)
                let attributes = try #require(layout.layoutAttributesForSupplementaryView(ofKind: NSCollectionView.elementKindSectionHeader, at: index))
                #expect(abs(attributes.frame.width - browser.collection.bounds.width) < 0.5)
                sizingHeader.configure(title: group.title, count: group.indexes.count, subtitle: group.subtitle)
                let expectedHeight = sizingHeader.requiredHeight(forWidth: browser.collection.bounds.width)
                #expect(abs(attributes.frame.height - expectedHeight) < 0.5)
                let header = try #require(browser.collection.supplementaryView(forElementKind: NSCollectionView.elementKindSectionHeader, at: index) as? FileGroupHeader)
                #expect(header.window === window && header.frame == attributes.frame)
                try expectCompleteFolderPathText(in: header)
                #expect(header.subtitleLabel.stringValue == group.subtitle)
                if section == 0 {
                    if let previous = heights[width] { #expect(previous == attributes.frame.height) }
                    heights[width] = attributes.frame.height
                }
            }
            #expect(browser.entries == entries && browser.selected.map(\.id) == [entries[1].id])
        }
        let narrowHeight = try #require(heights[360]), wideHeight = try #require(heights[720])
        #expect(narrowHeight > wideHeight)
        #expect(selectionChanges == 0)
    }

    @Test func normalCompanionRowsStayVisibleWhenPanesRearrange() async throws {
        let fixture = try FolderPathGroupingFixture(); defer { try? fixture.cleanup() }
        let allEntries = try fixture.entries()
        let entries = [allEntries[0], allEntries[1], allEntries[3]]
        let saved = SavedTab(path: nil, options: BrowseOptions(), icons: true, companionPath: fixture.root.path,
                             companionViewMode: "list", companionIconGrouping: "name", paneVertical: false)
        try await withFolderPathGroupingWindow(saved: saved) { controller, _ in
            let pane = try #require(controller.companion)
            let window = try #require(controller.window)
            window.setContentSize(NSSize(width: 1100, height: 900))
            pane.browser.viewMode = .list
            pane.browser.iconGrouping = .name
            pane.browser.display(entries, directory: fixture.root)
            let collection = pane.browser.collection
            let layout = try #require(collection.collectionViewLayout)
            let groups = FileGrouping.name.sections(in: entries)
            for sideBySide in [false, true, false, true] {
                if sideBySide { controller.arrangePanesVertically(nil) }
                else { controller.arrangePanesHorizontally(nil) }
                try #require(window.contentView).layoutSubtreeIfNeeded()
                collection.layoutSubtreeIfNeeded()
                for (section, group) in groups.enumerated() {
                    for itemIndex in group.indexes.indices {
                        let path = IndexPath(item: itemIndex, section: section)
                        let item = try #require(collection.item(at: path))
                        let label = try #require(item.textField)
                        let icon = try #require(item.imageView)
                        let attributes = try #require(layout.layoutAttributesForItem(at: path))
                        #expect(item.view.frame == attributes.frame)
                        #expect(item.view.frame.maxX <= collection.bounds.width + 0.5)
                        #expect(!label.visibleRect.isEmpty)
                        #expect(!icon.visibleRect.isEmpty)
                        #expect(label.convert(label.bounds, to: collection).intersects(collection.visibleRect))
                    }
                }
                #expect(pane.browser.entries == entries && pane.browser.iconGrouping == .name)
            }
        }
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
