import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

@MainActor
private func calendarPopup(in view: NSView, label: String) -> NSPopUpButton? {
    if let popup = view as? NSPopUpButton, popup.accessibilityLabel() == label { return popup }
    for child in view.subviews {
        if let popup = calendarPopup(in: child, label: label) { return popup }
    }
    return nil
}

@MainActor
private func selectCalendarValue(_ raw: String, in popup: NSPopUpButton) throws {
    popup.selectItem(at: try #require(popup.itemArray.firstIndex { $0.representedObject as? String == raw }))
    #expect(NSApp.sendAction(try #require(popup.action), to: popup.target, from: popup))
}

@MainActor
private func withCalendarGroupingWindow(saved: SavedTab? = nil, configure: (UserDefaults) -> Void = { _ in }, _ body: @MainActor (ExplorerWindow, UserDefaults) async throws -> Void) async throws {
    let application = NSApplication.shared
    let previousDelegate = application.delegate
    let previousTabs = UserDefaults.standard.object(forKey: "tabs")
    let suite = "CalendarGrouping-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defaults.set(true, forKey: "rememberFolderLayout")
    configure(defaults)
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
        UserDefaults.standard.set(previousTabs, forKey: "tabs")
        defaults.removePersistentDomain(forName: suite)
    }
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
    try await body(controller, defaults)
}

extension AppKitWindowTests {
@Suite(.timeLimit(.minutes(1))) @MainActor
struct CalendarGroupingTests {
    @Test func applicationViewMenuContainsAndRoutesEveryDateUnit() async throws {
        let root = try AppKitWindowTests.temporaryRoot("CalendarMainMenu-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = SavedTab(path: nil, options: BrowseOptions(), icons: true, companionPath: root.path)
        try await withCalendarGroupingWindow(saved: saved) { controller, _ in
            let previousMain = NSApp.mainMenu, previousWindows = NSApp.windowsMenu, previousServices = NSApp.servicesMenu
            defer {
                NSApp.mainMenu = previousMain
                NSApp.windowsMenu = previousWindows
                NSApp.servicesMenu = previousServices
            }
            controller.history.visit(root)
            controller.application.installMenus()
            let view = try #require(NSApp.mainMenu?.item(withTitle: "View")?.submenu)
            let grouping = try #require(view.item(withTitle: "Group By")?.submenu)
            let pane = try #require(controller.companion)
            for secondary in [false, true] {
                controller.secondaryIsActive = secondary
                let inactive = secondary ? controller.browser : pane.browser
                let unchanged = inactive.groupDateUnit
                for field in [FileGrouping.dateModified, .dateCreated] {
                    let units = try #require(grouping.item(withTitle: field.title)?.submenu)
                    #expect(units.items.map(\.title) == ["Year", "Month", "Day"])
                    for (item, unit) in zip(units.items, FileGroupDateUnit.allCases) {
                        #expect(item.target == nil)
                        let action = try #require(item.action)
                        #expect(action == #selector(ExplorerWindow.changeDateGrouping(_:)))
                        #expect(NSApp.sendAction(action, to: controller, from: item))
                        #expect(controller.commandBrowser.iconGrouping == field)
                        #expect(controller.commandBrowser.groupDateUnit == unit)
                        #expect(inactive.groupDateUnit == unchanged)
                        #expect(controller.validateMenuItem(item) && item.state == .on)
                    }
                }
            }
        }
    }

    @Test func companionRestoresDestinationUnitBeforeItsFirstPartialListing() async throws {
        let root = try AppKitWindowTests.temporaryRoot("CalendarPartial-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let initial = root.appendingPathComponent("Initial", isDirectory: true)
        let destination = root.appendingPathComponent("Day", isDirectory: true)
        try FileManager.default.createDirectory(at: initial, withIntermediateDirectories: false)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
        var dates = Calendar(identifier: .gregorian)
        dates.timeZone = .current
        for index in 0..<300 {
            let file = destination.appendingPathComponent("item\(index).txt")
            try Data([65]).write(to: file)
            let date = try #require(dates.date(from: DateComponents(year: 2000, month: 1, day: index % 3 + 1, hour: 12)))
            try FileManager.default.setAttributes([.creationDate: date], ofItemAtPath: file.path)
        }
        let saved = SavedTab(path: nil, options: BrowseOptions(), icons: true, companionPath: initial.path,
                             iconGrouping: "dateModified", companionViewMode: "list", companionIconGrouping: "dateCreated",
                             groupDateUnit: "month", companionGroupDateUnit: "year")
        try await withCalendarGroupingWindow(saved: saved, configure: { defaults in
            defaults.set([destination.path: ["group": "dateCreated", "groupDateUnit": "day", "groupDirection": "descending"]], forKey: "folderLayouts")
        }) { controller, _ in
            let pane = try #require(controller.companion)
            controller.secondaryIsActive = true
            #expect(pane.browser.groupDateUnit == .year)
            let previousSelection = pane.browser.selectionChanged
            let previousChanged = pane.changed, previousError = pane.reportError
            let (finished, continuation) = AsyncThrowingStream<Void, Error>.makeStream()
            var snapshots: [Int] = []
            defer {
                pane.browser.selectionChanged = previousSelection
                pane.changed = previousChanged
                pane.reportError = previousError
                continuation.finish()
            }
            pane.browser.selectionChanged = { [weak pane] selected in
                previousSelection?(selected)
                guard let pane, pane.location == destination else { return }
                snapshots.append(pane.browser.entries.count)
                #expect(pane.browser.groupDateUnit == .day)
                #expect(pane.browser.iconGrouping == .dateCreated && pane.browser.groupDirection == .descending)
                #expect(pane.browser.numberOfSections(in: pane.browser.collection) == 3)
                #expect(controller.browser.groupDateUnit == .month)
            }
            pane.changed = { [weak pane] in
                previousChanged?()
                if pane?.location == destination { continuation.yield(()); continuation.finish() }
            }
            pane.reportError = { continuation.finish(throwing: $0) }
            pane.navigate(destination)
            for try await _ in finished { break }
            try Task.checkCancellation()
            #expect(snapshots == [250, 300])
            #expect(controller.saved.companionGroupDateUnit == "day")
        }
    }

    @Test func dateMenusSelectTheFieldAndUnitOnlyInTheActivePane() async throws {
        let root = try AppKitWindowTests.temporaryRoot("CalendarMenus-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = SavedTab(path: nil, options: BrowseOptions(), icons: true, companionPath: root.path, iconGrouping: "dateModified", companionIconGrouping: "dateCreated", groupDirection: "descending", companionGroupDirection: "ascending", groupDateUnit: "year", companionGroupDateUnit: "month")
        try await withCalendarGroupingWindow(saved: saved) { controller, defaults in
            let primary = root.appendingPathComponent("Primary")
            controller.history.visit(primary)
            let pane = try #require(controller.companion)
            let primaryOptions = controller.options, companionOptions = pane.options
            controller.browser.viewMode = .tiles
            pane.browser.viewMode = .list
            for secondary in [false, true] {
                controller.secondaryIsActive = secondary
                let active = controller.commandBrowser
                let inactive = secondary ? controller.browser : pane.browser
                let untouchedUnit = inactive.groupDateUnit, untouchedGroup = inactive.iconGrouping
                let direction = active.groupDirection
                for grouping in [FileGrouping.dateModified, .dateCreated] {
                    let menu = fileGroupingMenu(target: controller)
                    let parent = try #require(menu.items.first { $0.representedObject as? String == grouping.rawValue })
                    let submenu = try #require(parent.submenu)
                    #expect(submenu.items.map(\.title) == ["Year", "Month", "Day"])
                    for (index, unit) in FileGroupDateUnit.allCases.enumerated() {
                        submenu.performActionForItem(at: index)
                        #expect(active.iconGrouping == grouping)
                        #expect(active.groupDateUnit == unit)
                        #expect(active.groupDirection == direction)
                        #expect(inactive.groupDateUnit == untouchedUnit && inactive.iconGrouping == untouchedGroup)
                        for (candidateIndex, candidate) in submenu.items.enumerated() {
                            #expect(controller.validateMenuItem(candidate))
                            #expect(candidate.state == (candidateIndex == index ? .on : .off))
                        }
                        let stored = try #require(defaults.dictionary(forKey: "folderLayouts")?[(secondary ? root : primary).path] as? [String: Any])
                        #expect(stored["groupDateUnit"] as? String == unit.rawValue)
                    }
                }
                let other = try #require(fileGroupingMenu(target: controller).items.first { $0.representedObject as? String == "dateModified" }?.submenu?.items.first)
                _ = controller.validateMenuItem(other)
                #expect(other.state == .off)
            }
            #expect(controller.options == primaryOptions && pane.options == companionOptions)
            #expect(controller.browser.viewMode == .tiles && pane.browser.viewMode == .list)
        }
    }

    @Test func layoutPickerDisablesNonDateUnitsAndRoutesEnabledChangesPerPane() async throws {
        let root = try AppKitWindowTests.temporaryRoot("CalendarPicker-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let saved = SavedTab(path: nil, options: BrowseOptions(), icons: true, companionPath: root.path, iconGrouping: "dateCreated", companionIconGrouping: "dateModified", groupDateUnit: "day", companionGroupDateUnit: "month")
        try await withCalendarGroupingWindow(saved: saved) { controller, _ in
            controller.history.visit(root.appendingPathComponent("Primary"))
            let pane = try #require(controller.companion)
            for secondary in [false, true] {
                controller.secondaryIsActive = secondary
                let active = controller.commandBrowser
                let inactive = secondary ? controller.browser : pane.browser
                let untouchedUnit = inactive.groupDateUnit
                let direction = active.groupDirection
                let picker = controller.makeLayoutPicker()
                picker.loadViewIfNeeded()
                let grouping = try #require(calendarPopup(in: picker.view, label: "Group by"))
                let unit = try #require(calendarPopup(in: picker.view, label: "Date unit"))
                #expect(unit.itemTitles == ["Year", "Month", "Day"])
                #expect(unit.selectedItem?.representedObject as? String == active.groupDateUnit.rawValue)
                for field in ["dateModified", "dateCreated"] {
                    try selectCalendarValue(field, in: grouping)
                    #expect(unit.isEnabled)
                    for value in FileGroupDateUnit.allCases {
                        try selectCalendarValue(value.rawValue, in: unit)
                        #expect(active.groupDateUnit == value)
                        #expect(inactive.groupDateUnit == untouchedUnit)
                    }
                }
                for field in ["none", "kind", "name", "size"] {
                    try selectCalendarValue(field, in: grouping)
                    #expect(!unit.isEnabled)
                    picker.groupDateUnitChanged?(.year)
                    #expect(active.groupDateUnit == .day)
                }
                #expect(active.groupDirection == direction)
            }
        }
    }

    @Test func settingsDisableUnitsForNonDateGroupsAndKeepModifiedDirectionMigration() async throws {
        try await withCalendarGroupingWindow { controller, defaults in
            let previousAppearance = NSApp.appearance
            defer { NSApp.appearance = previousAppearance }
            var changes: [String] = []
            let settings = ExplorerSettings(defaults: defaults, terminalApps: [], currentFolder: { nil }) { _, key in changes.append(key) }
            defer { settings.close() }
            let content = try #require(settings.window?.contentView)
            let tabs = try #require(content.subviews.compactMap { $0 as? NSTabView }.first)
            let layout = try #require(tabs.tabViewItems.first { $0.identifier as? String == "Layout" }?.view)
            let grouping = try #require(calendarPopup(in: layout, label: "Group by:"))
            let unit = try #require(calendarPopup(in: layout, label: "Date unit:"))
            #expect(unit.itemTitles == ["Year", "Month", "Day"])
            #expect(unit.selectedItem?.representedObject as? String == "year")
            #expect(!unit.isEnabled)
            for field in ["dateModified", "dateCreated"] {
                try selectCalendarValue(field, in: grouping)
                #expect(unit.isEnabled)
                for value in FileGroupDateUnit.allCases {
                    try selectCalendarValue(value.rawValue, in: unit)
                    settings.values.apply(to: controller)
                    #expect(defaults.string(forKey: "defaultGroupDateUnit") == value.rawValue)
                    #expect(controller.browser.groupDateUnit == value)
                    #expect(controller.browser.groupDirection == (field == "dateModified" ? .descending : .ascending))
                }
            }
            for field in ["none", "kind", "name", "size"] {
                try selectCalendarValue(field, in: grouping)
                #expect(!unit.isEnabled)
            }
            #expect(changes.filter { $0 == "defaultGroupDateUnit" }.count == 6)
        }
    }

    @Test func folderUnitsRoundTripWithoutOverwritingOtherFolderOrSortMetadata() async throws {
        try await withCalendarGroupingWindow { controller, defaults in
            let one = URL(fileURLWithPath: "/calendar-one"), two = URL(fileURLWithPath: "/calendar-two")
            defaults.set("day", forKey: "defaultGroupDateUnit")
            defaults.set([one.path: ["group": "dateModified", "sort": "size", "ascending": false],
                          two.path: ["group": "dateCreated", "groupDateUnit": "month"]], forKey: "folderLayouts")
            let values = ExplorerSettingsValues(defaults: defaults)
            #expect(values.groupDateUnit(for: one) == .year)
            #expect(values.groupDateUnit(for: two) == .month)
            #expect(values.groupDateUnit(for: nil) == .day)
            controller.history.visit(one)
            values.apply(to: controller)
            #expect(controller.browser.groupDateUnit == .year)
            for unit in FileGroupDateUnit.allCases {
                controller.browser.groupDateUnit = unit
                values.saveGrouping(from: controller.browser, folder: one)
                #expect(values.groupDateUnit(for: one) == unit)
                #expect(values.groupDateUnit(for: two) == .month)
                let stored = try #require(defaults.dictionary(forKey: "folderLayouts")?[one.path] as? [String: Any])
                #expect(stored["sort"] as? String == "size" && stored["ascending"] as? Bool == false)
            }
            controller.history.visit(two)
            values.apply(to: controller)
            #expect(controller.browser.groupDateUnit == .month)
            let invalidValues: [Any] = ["week", 7, true, ["day"]]
            for invalid in invalidValues {
                defaults.set([one.path: ["groupDateUnit": invalid]], forKey: "folderLayouts")
                #expect(values.groupDateUnit(for: one) == .year)
            }
            defaults.set(false, forKey: "rememberFolderLayout")
            #expect(values.groupDateUnit(for: one) == .day)
            defaults.set("invalid", forKey: "defaultGroupDateUnit")
            #expect(values.groupDateUnit(for: one) == .year)
        }
    }

    @Test func sessionUnitsRestoreIndependentlyAndSurviveCompanionFolderChanges() async throws {
        let root = try AppKitWindowTests.temporaryRoot("CalendarSession-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let cases: [(String?, String?, FileGroupDateUnit, FileGroupDateUnit)] = [
            (nil, nil, .year, .year), ("week", "invalid", .year, .year),
            ("day", "month", .day, .month), ("month", "day", .month, .day)
        ]
        for (primaryUnit, companionUnit, expectedPrimary, expectedCompanion) in cases {
            let saved = SavedTab(path: nil, options: BrowseOptions(), icons: true, companionPath: root.path, iconGrouping: "dateModified", companionIconGrouping: "dateCreated", groupDateUnit: primaryUnit, companionGroupDateUnit: companionUnit)
            let restored = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(saved))
            try await withCalendarGroupingWindow(saved: restored, configure: { defaults in
                defaults.set("day", forKey: "defaultGroupDateUnit")
            }) { controller, defaults in
                let pane = try #require(controller.companion)
                #expect(controller.browser.groupDateUnit == expectedPrimary)
                #expect(pane.browser.groupDateUnit == expectedCompanion)
                #expect(controller.browser.groupDirection == .descending && pane.browser.groupDirection == .ascending)
                controller.history.visit(root)
                let roundTrip = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(controller.saved))
                #expect(roundTrip.path == roundTrip.companionPath)
                #expect(roundTrip.groupDateUnit == expectedPrimary.rawValue)
                #expect(roundTrip.companionGroupDateUnit == expectedCompanion.rawValue)
                let next = root.appendingPathComponent("Next")
                defaults.set([next.path: ["group": "dateCreated", "groupDateUnit": "month"]], forKey: "folderLayouts")
                pane.restoreGrouping?(next)
                #expect(pane.browser.groupDateUnit == .month)
                #expect(controller.browser.groupDateUnit == expectedPrimary)
                controller.history.visit(root.appendingPathComponent("Primary"))
                controller.rememberFolderLayout()
                let folders = try #require(defaults.dictionary(forKey: "folderLayouts"))
                #expect((folders[root.path] as? [String: Any])?["groupDateUnit"] as? String == "month")
                #expect((folders[controller.history.current!.path] as? [String: Any])?["groupDateUnit"] as? String == expectedPrimary.rawValue)
            }
        }
    }

    @Test(arguments: [FileBrowser.ViewMode.icons, .list, .tiles])
    func unitAndDirectionChangesKeepCollectionSelectionAndDragIndexes(_ mode: FileBrowser.ViewMode) throws {
        _ = NSApplication.shared
        let root = try AppKitWindowTests.temporaryRoot("CalendarIndexes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let dates = [(2000, 1, 3), (2000, 1, 4), (2000, 2, 4), (2001, 2, 4)]
        let entries = try dates.enumerated().map { index, parts in
            let url = root.appendingPathComponent("item\(index).txt")
            try Data([65]).write(to: url)
            let date = try #require(calendar.date(from: DateComponents(year: parts.0, month: parts.1, day: parts.2, hour: 12)))
            try FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
            return try FileEntry(url: url)
        }
        let browser = FileBrowser()
        browser.loadViewIfNeeded()
        browser.viewMode = mode
        browser.display(entries, directory: root)
        browser.select(urls: [entries[1].url, entries[3].url])
        var selectionChanges = 0
        browser.selectionChanged = { _ in selectionChanges += 1 }
        for field in [FileGrouping.dateModified, .dateCreated] {
            browser.iconGrouping = field
            for unit in FileGroupDateUnit.allCases {
                browser.groupDateUnit = unit
                let ascending = unit == .year ? [[0, 1, 2], [3]] : unit == .month ? [[0, 1], [2], [3]] : [[0], [1], [2], [3]]
                for direction in FileGroupDirection.allCases {
                    browser.groupDirection = direction
                    let expected = direction == .ascending ? ascending : Array(ascending.reversed())
                    #expect(browser.numberOfSections(in: browser.collection) == expected.count)
                    var selectedPaths = Set<IndexPath>()
                    for (section, indexes) in expected.enumerated() {
                        #expect(browser.collectionView(browser.collection, numberOfItemsInSection: section) == indexes.count)
                        for (item, index) in indexes.enumerated() {
                            let path = IndexPath(item: item, section: section)
                            let writer = browser.collectionView(browser.collection, pasteboardWriterForItemAt: path) as? NSURL
                            #expect(writer as URL? == entries[index].url)
                            if [1, 3].contains(index) { selectedPaths.insert(path) }
                        }
                    }
                    #expect(browser.collection.selectionIndexPaths == selectedPaths)
                    #expect(Set(browser.selected.map(\.id)) == Set([entries[1].id, entries[3].id]))
                    #expect(browser.entries == entries && browser.viewMode == mode)
                }
            }
        }
        #expect(selectionChanges == 0)
    }
}
}
