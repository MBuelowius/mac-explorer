import AppKit
import Testing
@testable import MacExplorer

@MainActor
private final class CommandBarActionRecorder: NSObject, NSMenuItemValidation {
    var rejectCopy = false
    var copies = 0
    var previewToggles = 0
    var validationCalls = 0

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        validationCalls += 1
        return !rejectCopy || item.action != #selector(copy(_:))
    }

    @objc func copy(_ sender: Any?) { copies += 1 }
    @objc func togglePreviewPane(_ sender: Any?) { previewToggles += 1 }
}

@MainActor
private func withCommandBarDefaults(_ body: (UserDefaults, String) throws -> Void) throws {
    let suite = "MacExplorerCommandBarTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    try body(defaults, suite)
}

@MainActor
private func makeCommandBar(defaults: UserDefaults, target: CommandBarActionRecorder,
                            width: CGFloat = 1200, sortMenu: NSMenu? = nil) -> FilesCommandBar {
    _ = NSApplication.shared
    let bar = FilesCommandBar(target: target, newMenu: NSMenu(title: "New"),
                              sortMenu: sortMenu ?? NSMenu(title: "Sort"), filterMenu: NSMenu(title: "Filter"),
                              viewMenu: NSMenu(title: "Layout"), moreMenu: NSMenu(title: "More"), defaults: defaults)
    bar.frame = NSRect(x: 0, y: 0, width: width, height: 40)
    bar.update(hasLocation: true, selectionCount: 1, canPaste: true, isOperating: false)
    return bar
}

@MainActor
private func commandBarButtons(in view: NSView) -> [NSButton] {
    view.subviews.flatMap { child in
        if let button = child as? NSButton { return [button] }
        return commandBarButtons(in: child)
    }
}

@MainActor
private func commandButton(_ id: String, in bar: FilesCommandBar) throws -> NSButton {
    try #require(commandBarButtons(in: bar).first { $0.identifier?.rawValue == id })
}

@MainActor
private func invokeCommandMenu(_ title: String, in menu: NSMenu) throws {
    menu.delegate?.menuNeedsUpdate?(menu)
    menu.update()
    let index = try #require(menu.items.firstIndex { $0.title == title })
    #expect(menu.items[index].isEnabled)
    menu.performActionForItem(at: index)
}

@Suite(.serialized) @MainActor
struct CommandBarCustomizationTests {
    private let defaultOrder = ["new", "cut", "copy", "paste", "rename", "share", "trash",
                                "selection", "sort", "filter", "layout", "preview", "dual-pane", "more"]

    @Test func layoutDefersTargetValidationUntilMenuPreparation() throws {
        try withCommandBarDefaults { defaults, _ in
            let target = CommandBarActionRecorder()
            target.rejectCopy = true
            let bar = makeCommandBar(defaults: defaults, target: target, width: 40)
            #expect(target.validationCalls == 0)
            bar.menuNeedsUpdate(bar.overflowMenu)
            #expect(target.validationCalls > 0)
            #expect(bar.overflowMenu.items.first { $0.representedObject as? String == "copy" }?.isEnabled == false)
            target.rejectCopy = false
            bar.menuNeedsUpdate(bar.overflowMenu)
            #expect(bar.overflowMenu.items.first { $0.representedObject as? String == "copy" }?.isEnabled == true)
        }
    }

    @Test func separateBarsMergeOrderAndVisibilityInsteadOfOverwritingEachOther() throws {
        try withCommandBarDefaults { defaults, suite in
            let target = CommandBarActionRecorder()
            let first = makeCommandBar(defaults: defaults, target: target)
            let otherDefaults = try #require(UserDefaults(suiteName: suite))
            let second = makeCommandBar(defaults: otherDefaults, target: target)
            let stalePreviewMenu = try #require(commandButton("preview", in: second).menu)
            try invokeCommandMenu("Move Earlier", in: try #require(commandButton("copy", in: first).menu))
            try invokeCommandMenu("Remove", in: stalePreviewMenu)
            let expected = ["new", "copy", "cut", "paste", "rename", "share", "trash",
                            "selection", "sort", "filter", "layout", "preview", "dual-pane", "more"]
            #expect(defaults.stringArray(forKey: "fileCommandOrder") == expected)
            #expect(defaults.stringArray(forKey: "hiddenFileCommandIDs") == ["preview"])
            first.update(hasLocation: true, selectionCount: 1, canPaste: true, isOperating: false)
            #expect(try commandButton("preview", in: first).isHidden)
            try invokeCommandMenu("Remove", in: try #require(commandButton("copy", in: first).menu))
            let reloaded = makeCommandBar(defaults: defaults, target: target)
            #expect(defaults.stringArray(forKey: "fileCommandOrder") == expected)
            #expect(defaults.stringArray(forKey: "hiddenFileCommandIDs") == ["copy", "preview"])
            #expect(try commandButton("preview", in: reloaded).isHidden)
            #expect(try commandButton("copy", in: reloaded).isHidden)
            try invokeCommandMenu("Restore Default Commands", in: second.makeCustomizationMenu())
            #expect(defaults.stringArray(forKey: "fileCommandOrder") == defaultOrder)
            #expect(defaults.stringArray(forKey: "hiddenFileCommandIDs") == [])
        }
    }

    @Test func migratesLegacyTitlesToStableIDsAndReloadsTheSamePreferences() throws {
        try withCommandBarDefaults { defaults, suite in
            defaults.set(["Copy", "Dual Pane", "Copy", "Retired Command", "More", 42] as [Any], forKey: "hiddenFileCommands")
            let target = CommandBarActionRecorder()
            let bar = makeCommandBar(defaults: defaults, target: target)
            #expect(defaults.stringArray(forKey: "fileCommandOrder") == defaultOrder)
            #expect(defaults.stringArray(forKey: "hiddenFileCommandIDs") == ["copy", "dual-pane"])
            #expect(defaults.object(forKey: "hiddenFileCommands") == nil)
            #expect(try commandButton("copy", in: bar).isHidden)
            #expect(try commandButton("dual-pane", in: bar).isHidden)
            #expect(try !commandButton("more", in: bar).isHidden)

            let reloadedDefaults = try #require(UserDefaults(suiteName: suite))
            let reloaded = makeCommandBar(defaults: reloadedDefaults, target: target)
            let choices = reloaded.makeCustomizationMenu().items
            #expect(choices.first { $0.representedObject as? String == "copy" }?.state == .off)
            #expect(choices.first { $0.representedObject as? String == "dual-pane" }?.state == .off)
            #expect(choices.first { $0.representedObject as? String == "paste" }?.state == .on)
        }
    }

    @Test func normalizesUnknownDuplicateMixedAndCrossGroupIDsWithoutDroppingCommands() throws {
        try withCommandBarDefaults { defaults, _ in
            defaults.set(["preview", "trash", "copy", "preview", "sort", "removed-command", 7, "new"] as [Any], forKey: "fileCommandOrder")
            defaults.set(["copy", "copy", "more", "removed-command", false, "preview"] as [Any], forKey: "hiddenFileCommandIDs")
            defaults.set(["Paste"], forKey: "hiddenFileCommands")
            let target = CommandBarActionRecorder()
            let bar = makeCommandBar(defaults: defaults, target: target)
            let expected = ["trash", "copy", "new", "cut", "paste", "rename", "share",
                            "preview", "sort", "selection", "filter", "layout", "dual-pane", "more"]
            #expect(defaults.stringArray(forKey: "fileCommandOrder") == expected)
            #expect(defaults.stringArray(forKey: "hiddenFileCommandIDs") == ["copy", "preview"])
            let savedOrder = try #require(defaults.stringArray(forKey: "fileCommandOrder"))
            #expect(Set(savedOrder) == Set(defaultOrder))
            #expect(bar.makeCustomizationMenu().items.compactMap { $0.representedObject as? String } == expected.filter { $0 != "more" })
            #expect(try !commandButton("paste", in: bar).isHidden)
            _ = makeCommandBar(defaults: defaults, target: target)
            #expect(defaults.stringArray(forKey: "fileCommandOrder") == expected)
            #expect(defaults.stringArray(forKey: "hiddenFileCommandIDs") == ["copy", "preview"])
        }
    }

    @Test func malformedPreferenceContainersRecoverDefaultsAndLegacyVisibility() throws {
        try withCommandBarDefaults { defaults, _ in
            defaults.set(["copy": 1], forKey: "fileCommandOrder")
            defaults.set("copy", forKey: "hiddenFileCommandIDs")
            defaults.set(["Paste", "Rename"], forKey: "hiddenFileCommands")
            let target = CommandBarActionRecorder()
            let bar = makeCommandBar(defaults: defaults, target: target)
            let paste = try commandButton("paste", in: bar)
            let rename = try commandButton("rename", in: bar)
            let copy = try commandButton("copy", in: bar)
            #expect(defaults.stringArray(forKey: "fileCommandOrder") == defaultOrder)
            #expect(defaults.stringArray(forKey: "hiddenFileCommandIDs") == ["paste", "rename"])
            #expect(paste.isHidden)
            #expect(rename.isHidden)
            #expect(!copy.isHidden)
        }
    }

    @Test func nativeContextActionsMoveWithinGroupsRemoveImmediatelyAndResetAcrossReload() throws {
        try withCommandBarDefaults { defaults, suite in
            let target = CommandBarActionRecorder()
            let bar = makeCommandBar(defaults: defaults, target: target)
            let copy = try commandButton("copy", in: bar)
            let copyMenu = try #require(copy.menu)
            #expect(copyMenu.items.map(\.title) == ["Customize Toolbar…", "Remove", "", "Move Earlier", "Move Later"])
            #expect(copyMenu.items.first?.target === bar)
            try invokeCommandMenu("Move Earlier", in: copyMenu)
            let cut = try commandButton("cut", in: bar)
            #expect(copy.convert(copy.bounds, to: bar).minX < cut.convert(cut.bounds, to: bar).minX)
            try invokeCommandMenu("Move Later", in: try #require(commandButton("sort", in: bar).menu))
            try invokeCommandMenu("Remove", in: try #require(copy.menu))
            #expect(copy.isHidden)
            #expect(defaults.stringArray(forKey: "hiddenFileCommandIDs") == ["copy"])
            let moved = ["new", "copy", "cut", "paste", "rename", "share", "trash",
                         "selection", "filter", "sort", "layout", "preview", "dual-pane", "more"]
            #expect(defaults.stringArray(forKey: "fileCommandOrder") == moved)
            for (id, title) in [("trash", "Move Later"), ("selection", "Move Earlier"), ("more", "Remove")] {
                let menu = try #require(commandButton(id, in: bar).menu)
                let index = try #require(menu.items.firstIndex { $0.title == title })
                #expect(!menu.items[index].isEnabled)
                menu.performActionForItem(at: index)
            }
            #expect(defaults.stringArray(forKey: "fileCommandOrder") == moved)
            #expect(defaults.stringArray(forKey: "hiddenFileCommandIDs") == ["copy"])

            let reloaded = makeCommandBar(defaults: try #require(UserDefaults(suiteName: suite)), target: target)
            #expect(try commandButton("copy", in: reloaded).isHidden)
            #expect(reloaded.makeCustomizationMenu().items.compactMap { $0.representedObject as? String } == moved.filter { $0 != "more" })
            try invokeCommandMenu("Restore Default Commands", in: reloaded.makeCustomizationMenu())
            #expect(defaults.stringArray(forKey: "fileCommandOrder") == defaultOrder)
            #expect(defaults.stringArray(forKey: "hiddenFileCommandIDs") == [])
            #expect(try !commandButton("copy", in: reloaded).isHidden)
            let restored = makeCommandBar(defaults: defaults, target: target)
            #expect(restored.makeCustomizationMenu().items.compactMap { $0.representedObject as? String } == defaultOrder.filter { $0 != "more" })
            #expect(restored.makeCustomizationMenu().items.filter { $0.representedObject is String }.allSatisfy { $0.state == .on })
        }
    }

    @Test func customizationRetainsLocationSelectionPasteAndBusyState() throws {
        try withCommandBarDefaults { defaults, _ in
            let target = CommandBarActionRecorder()
            let bar = makeCommandBar(defaults: defaults, target: target)
            try invokeCommandMenu("Remove", in: try #require(commandButton("copy", in: bar).menu))
            bar.update(hasLocation: true, selectionCount: 1, canPaste: true, isOperating: true)
            try invokeCommandMenu("Copy", in: bar.makeCustomizationMenu())
            #expect(try !commandButton("copy", in: bar).isHidden)
            #expect(try commandButton("copy", in: bar).isEnabled)
            for id in ["new", "cut", "paste", "rename", "trash"] {
                #expect(try !commandButton(id, in: bar).isEnabled)
            }
            #expect(try commandButton("share", in: bar).isEnabled)
            bar.update(hasLocation: true, selectionCount: 2, canPaste: false, isOperating: false)
            #expect(try commandButton("rename", in: bar).isHidden)
            #expect(try !commandButton("paste", in: bar).isEnabled)
            bar.update(hasLocation: true, selectionCount: 0, canPaste: false, isOperating: false)
            for id in ["cut", "copy", "rename", "share", "trash"] {
                #expect(try commandButton(id, in: bar).isHidden)
            }
            try invokeCommandMenu("Restore Default Commands", in: bar.makeCustomizationMenu())
            #expect(try commandButton("copy", in: bar).isHidden)
            bar.update(hasLocation: false, selectionCount: 1, canPaste: true, isOperating: false)
            for id in ["new", "cut", "copy", "paste", "rename", "share", "trash"] {
                #expect(try commandButton(id, in: bar).isHidden)
            }
            for id in ["selection", "sort", "filter", "layout"] {
                #expect(try !commandButton(id, in: bar).isHidden)
                #expect(try !commandButton(id, in: bar).isEnabled)
            }
            bar.update(hasLocation: true, selectionCount: 1, canPaste: true, isOperating: false)
            #expect(try !commandButton("copy", in: bar).isHidden)
            #expect(try commandButton("paste", in: bar).isEnabled)
        }
    }

    @Test func compactOverflowKeepsConfiguredGroupOrderVisibilityAndValidation() throws {
        try withCommandBarDefaults { defaults, _ in
            defaults.set(["trash", "copy", "new", "preview", "layout", "sort"], forKey: "fileCommandOrder")
            let target = CommandBarActionRecorder()
            target.rejectCopy = true
            let bar = makeCommandBar(defaults: defaults, target: target, width: 40)
            try invokeCommandMenu("Remove", in: try #require(commandButton("trash", in: bar).menu))
            bar.update(hasLocation: true, selectionCount: 1, canPaste: true, isOperating: true)
            let expected = ["copy", "new", "cut", "paste", "rename", "share",
                            "preview", "layout", "sort", "selection", "filter", "dual-pane", "more"]
            #expect(bar.overflowMenu.items.compactMap { $0.representedObject as? String } == expected)
            #expect(!bar.overflowMenu.autoenablesItems)
            bar.menuNeedsUpdate(bar.overflowMenu)
            bar.overflowMenu.update()
            for id in ["copy", "new", "cut", "paste", "rename"] {
                #expect(bar.overflowMenu.items.first { $0.representedObject as? String == id }?.isEnabled == false)
            }
            #expect(bar.overflowMenu.items.first { $0.representedObject as? String == "share" }?.isEnabled == true)
            #expect(bar.overflowMenu.items.last?.title == "Customize Toolbar…")
            #expect(bar.overflowMenu.items.last?.target === bar)
            #expect(try !commandButton("command-overflow", in: bar).isHidden)
            bar.update(hasLocation: false, selectionCount: 0, canPaste: false, isOperating: false)
            #expect(bar.overflowMenu.items.compactMap { $0.representedObject as? String } == Array(expected.suffix(7)))
            for id in ["layout", "sort", "selection", "filter"] {
                #expect(bar.overflowMenu.items.first { $0.representedObject as? String == id }?.isEnabled == false)
            }
            bar.update(hasLocation: true, selectionCount: 1, canPaste: true, isOperating: false)
            bar.menuNeedsUpdate(bar.overflowMenu)
            #expect(!bar.overflowMenu.items.contains { $0.representedObject as? String == "trash" })
            #expect(bar.overflowMenu.items.first { $0.representedObject as? String == "copy" }?.isEnabled == false)
            target.rejectCopy = false
            bar.update(hasLocation: true, selectionCount: 1, canPaste: true, isOperating: false)
            try invokeCommandMenu("Copy", in: bar.overflowMenu)
            #expect(target.copies == 1)
        }
    }

    @Test func baseRetentionProtectsMoreAndMenuRoutingSurvivesReordering() throws {
        try withCommandBarDefaults { defaults, _ in
            let target = CommandBarActionRecorder()
            let sortMenu = NSMenu(title: "Sort")
            let sortAction = sortMenu.addItem(withTitle: "Sort Choice", action: #selector(CommandBarActionRecorder.copy(_:)), keyEquivalent: "")
            sortAction.target = target
            let parent = NSMenuItem(title: "Original Sort", action: nil, keyEquivalent: "")
            parent.submenu = sortMenu
            let bar = makeCommandBar(defaults: defaults, target: target, width: 1200, sortMenu: sortMenu)
            try invokeCommandMenu("Move Earlier", in: try #require(commandButton("layout", in: bar).menu))
            var layoutAnchors: [NSView] = []
            bar.chooseLayout = { layoutAnchors.append($0) }
            let layout = try commandButton("layout", in: bar)
            layout.performClick(nil)
            #expect(layoutAnchors.first === layout)
            bar.frame.size.width = 40
            bar.needsLayout = true
            bar.layoutSubtreeIfNeeded()
            try invokeCommandMenu("Layout", in: bar.overflowMenu)
            #expect(layoutAnchors.count == 2)
            #expect(layoutAnchors.last === (try commandButton("command-overflow", in: bar)))
            try invokeCommandMenu("Preview", in: bar.overflowMenu)
            #expect(target.previewToggles == 1)
            let overflowSort = try #require(bar.overflowMenu.items.first { $0.representedObject as? String == "sort" }?.submenu)
            #expect(overflowSort !== sortMenu)
            #expect(parent.submenu === sortMenu)
            #expect(overflowSort.items.first?.target === target)
            try invokeCommandMenu("Sort Choice", in: overflowSort)
            #expect(target.copies == 1)

            bar.frame.size.width = 320
            bar.needsLayout = true
            bar.layoutSubtreeIfNeeded()
            for id in ["selection", "sort", "filter", "layout", "preview", "dual-pane", "more"] {
                #expect(try !commandButton(id, in: bar).isHidden)
            }
            #expect(try commandButton("new", in: bar).isHidden)
            bar.frame.size.width = 100
            bar.needsLayout = true
            bar.layoutSubtreeIfNeeded()
            #expect(try !commandButton("more", in: bar).isHidden)
            #expect(try !commandButton("command-overflow", in: bar).isHidden)
            #expect(try commandButton("selection", in: bar).isHidden)
        }
    }
}
