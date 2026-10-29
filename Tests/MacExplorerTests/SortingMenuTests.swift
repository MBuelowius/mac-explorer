import AppKit
import ExplorerCore
import Testing
@testable import MacExplorer

@MainActor
private func withSortingWindow(_ body: (ExplorerWindow) throws -> Void) rethrows {
    let application = NSApplication.shared
    let previousDelegate = application.delegate
    let previousLayouts = UserDefaults.standard.object(forKey: "folderLayouts")
    let delegate = ExplorerApp()
    application.delegate = delegate
    let controller = ExplorerWindow()
    controller.options = BrowseOptions()
    defer {
        defer { withExtendedLifetime(delegate) {} }
        controller.address.current = nil
        controller.companion?.stop()
        controller.companion?.address.current = nil
        controller.headerTabs.stopTracking()
        controller.window?.delegate = nil
        controller.close()
        application.delegate = previousDelegate
        UserDefaults.standard.set(previousLayouts, forKey: "folderLayouts")
    }
    try body(controller)
}

extension AppKitWindowTests {
@Suite(.serialized) @MainActor
struct SortingMenuTests {
    @Test func nativeMenuDispatchAndCheckmarksFollowTheActivePane() throws {
        try withSortingWindow { controller in
            let secondary = CompanionPane()
            secondary.options.sort = .size
            secondary.options.foldersFirst = false
            controller.companion = secondary
            controller.options.ascending = false
            let menu = controller.sortMenu()
            let fields = menu.items.filter { $0.action == #selector(ExplorerWindow.changeSort(_:)) }
            #expect(fields.map(\.title) == ["Name", "Date Modified", "Date Created", "Size", "Kind", "Tags", "Full Path"])
            #expect(fields.compactMap { $0.representedObject as? String } == SortField.allCases.map(\.rawValue))
            #expect(fields.allSatisfy { $0.target === controller })
            let created = try #require(fields.first { $0.representedObject as? String == "created" })
            menu.performActionForItem(at: menu.index(of: created))
            #expect(controller.options.sort == .created)
            #expect(!controller.options.ascending)
            #expect(secondary.options.sort == .size)
            #expect(secondary.options.ascending)

            controller.secondaryIsActive = true
            for raw in ["tags", "path"] {
                let item = try #require(fields.first { $0.representedObject as? String == raw })
                menu.performActionForItem(at: menu.index(of: item))
                #expect(secondary.options.sort.rawValue == raw)
                #expect(controller.options.sort == .created)
                for choice in fields {
                    #expect(controller.validateMenuItem(choice))
                    #expect(choice.state == ((choice.representedObject as? String) == raw ? .on : .off))
                }
            }
            let descending = try #require(menu.items.first { $0.action == #selector(ExplorerWindow.toggleDescending(_:)) })
            let foldersFirst = try #require(menu.items.first { $0.action == #selector(ExplorerWindow.toggleFoldersFirst(_:)) })
            #expect(controller.validateMenuItem(descending))
            #expect(descending.state == .off)
            #expect(controller.validateMenuItem(foldersFirst))
            #expect(foldersFirst.state == .off)
            menu.performActionForItem(at: menu.index(of: descending))
            #expect(!secondary.options.ascending)
            #expect(!controller.options.ascending)

            controller.secondaryIsActive = false
            #expect(controller.validateMenuItem(created))
            #expect(created.state == .on)
            #expect(controller.validateMenuItem(foldersFirst))
            #expect(foldersFirst.state == .on)
            let invalid = NSMenuItem(title: "Unknown", action: #selector(ExplorerWindow.changeSort(_:)), keyEquivalent: "")
            invalid.representedObject = "unknown"
            invalid.tag = Int.max
            #expect(!controller.validateMenuItem(invalid))
            controller.changeSort(invalid)
            #expect(controller.options.sort == .created)
        }
    }

    @Test func settingsAndMenuShareChoicesAndPersistRawValues() throws {
        try withSortingWindow { controller in
            let suite = "MacExplorerSortingTests-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            defaults.set("path", forKey: "defaultSortField")
            defaults.set(false, forKey: "defaultSortAscending")
            let previousAppearance = NSApp.appearance
            defer { NSApp.appearance = previousAppearance }
            var changedKeys: [String] = []
            let settings = ExplorerSettings(defaults: defaults, terminalApps: [], currentFolder: { nil }) { _, key in changedKeys.append(key) }
            defer { settings.close() }
            let content = try #require(settings.window?.contentView)
            let tabs = try #require(content.subviews.compactMap { $0 as? NSTabView }.first)
            let layout = try #require(tabs.tabViewItems.first { $0.identifier as? String == "Layout" }?.view)
            @MainActor func findSortChoice(in view: NSView) -> NSPopUpButton? {
                if let popup = view as? NSPopUpButton, popup.accessibilityLabel() == "Sort by:" { return popup }
                for child in view.subviews {
                    if let popup = findSortChoice(in: child) { return popup }
                }
                return nil
            }
            let popup = try #require(findSortChoice(in: layout))
            let menuFields = controller.sortMenu().items.filter { $0.action == #selector(ExplorerWindow.changeSort(_:)) }
            #expect(popup.itemTitles == menuFields.map(\.title))
            #expect(popup.itemArray.compactMap { $0.representedObject as? String } == menuFields.compactMap { $0.representedObject as? String })
            #expect(popup.selectedItem?.representedObject as? String == "path")
            let secondary = CompanionPane()
            secondary.options.sort = .size
            controller.companion = secondary
            for raw in ["name", "modified", "kind", "size", "created", "tags", "path"] {
                let index = try #require(popup.itemArray.firstIndex { $0.representedObject as? String == raw })
                popup.selectItem(at: index)
                NSApp.sendAction(try #require(popup.action), to: popup.target, from: popup)
                #expect(defaults.string(forKey: "defaultSortField") == raw)
                settings.values.apply(to: controller)
                #expect(controller.options.sort.rawValue == raw)
                #expect(!controller.options.ascending)
                #expect(secondary.options.sort == .size)
            }
            #expect(changedKeys == Array(repeating: "defaultSortField", count: 7))
        }
    }

    @Test func existingTagsColumnDispatchesItsSortDescriptor() throws {
        _ = NSApplication.shared
        let browser = FileBrowser()
        browser.loadViewIfNeeded()
        let column = try #require(browser.table.tableColumns.first { $0.identifier.rawValue == "tags" })
        let prototype = try #require(column.sortDescriptorPrototype)
        #expect(prototype.key == SortField.tags.rawValue)
        var selections: [(SortField, Bool)] = []
        browser.sortChanged = { selections.append(($0, $1)) }
        browser.table.sortDescriptors = [prototype]
        browser.table.sortDescriptors = [NSSortDescriptor(key: "tags", ascending: false)]
        #expect(selections.map { $0.0 } == [.tags, .tags])
        #expect(selections.map { $0.1 } == [true, false])
    }
}
}
