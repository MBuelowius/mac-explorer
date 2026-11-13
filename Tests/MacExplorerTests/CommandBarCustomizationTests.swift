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
            #expect(copyMenu.items.map(\.title) == ["Customize Toolbar…", "", "Show Icon", "Show Label", "", "Remove", "", "Move Earlier", "Move Later"])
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
            #expect(try !commandButton("rename", in: bar).isHidden)
            #expect(try commandButton("rename", in: bar).isEnabled)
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

            let baseIDs = ["selection", "sort", "filter", "layout", "preview", "dual-pane", "more"]
            let baseWidth = try baseIDs.reduce(CGFloat.zero) { width, id in
                width + max(32, ceil(try commandButton(id, in: bar).fittingSize.width))
            }
            let overflowWidth = max(32, ceil(try commandButton("command-overflow", in: bar).fittingSize.width))
            bar.frame.size.width = 16 + 12 + baseWidth + overflowWidth + CGFloat(baseIDs.count) * 4
            bar.needsLayout = true
            bar.layoutSubtreeIfNeeded()
            for id in baseIDs {
                #expect(try !commandButton(id, in: bar).isHidden)
            }
            #expect(try commandButton("new", in: bar).isHidden)
            let moreWidth = max(32, ceil(try commandButton("more", in: bar).fittingSize.width))
            bar.frame.size.width = 16 + 12 + moreWidth + overflowWidth + 4
            bar.needsLayout = true
            bar.layoutSubtreeIfNeeded()
            #expect(try !commandButton("more", in: bar).isHidden)
            #expect(try !commandButton("command-overflow", in: bar).isHidden)
            #expect(try commandButton("selection", in: bar).isHidden)
        }
    }

    @Test func presentationDefaultsKeepNativeTitlesSymbolsAndAccessibleNames() throws {
        try withCommandBarDefaults { defaults, _ in
            let bar = makeCommandBar(defaults: defaults, target: CommandBarActionRecorder())
            let saved = try #require(defaults.dictionary(forKey: "fileCommandPresentation"))
            for id in FilesCommandBar.CommandID.allCases {
                let button = try commandButton(id.rawValue, in: bar)
                let entry = try #require(saved[id.rawValue] as? [String: Bool])
                #expect(entry == ["showIcon": true, "showLabel": id == .new])
                #expect(button.title == (id == .new ? "New" : ""))
                #expect(button.image != nil)
                #expect(button.imagePosition == (id == .new ? .imageLeading : .imageOnly))
                #expect(button.accessibilityLabel() == id.title)
                #expect(button.toolTip == id.title)
                #expect(button.focusRingType == .exterior)
                #expect(button.frame.width >= 32)
                let menu = try #require(button.menu)
                #expect(menu.items.first { $0.title == "Show Icon" }?.state == .on)
                #expect(menu.items.first { $0.title == "Show Icon" }?.isEnabled == (id == .new))
                #expect(menu.items.first { $0.title == "Show Label" }?.state == (id == .new ? .on : .off))
            }
        }
    }

    @Test func presentationTogglesRetainFixedIdentityAndGuardTheLastVisibleOption() throws {
        try withCommandBarDefaults { defaults, _ in
            let target = CommandBarActionRecorder()
            let bar = makeCommandBar(defaults: defaults, target: target)
            let copy = try commandButton("copy", in: bar)
            let image = try #require(copy.image)
            let menu = try #require(copy.menu)
            let icon = try #require(menu.items.first { $0.title == "Show Icon" })
            #expect(!icon.isEnabled)
            _ = bar.perform(try #require(icon.action), with: icon)
            #expect(copy.image === image)
            #expect(copy.title.isEmpty)

            try invokeCommandMenu("Show Label", in: menu)
            #expect(copy.title == "Copy")
            #expect(copy.imagePosition == .imageLeading)
            try invokeCommandMenu("Show Icon", in: menu)
            #expect(copy.image == nil)
            #expect(copy.imagePosition == .noImage)
            #expect(copy.title == "Copy")
            #expect(copy.accessibilityLabel() == "Copy")
            #expect(copy.toolTip == "Copy")
            #expect(copy.target === target)
            #expect(copy.action == #selector(CommandBarActionRecorder.copy(_:)))

            bar.menuNeedsUpdate(menu)
            let label = try #require(menu.items.first { $0.title == "Show Label" })
            #expect(label.state == .on)
            #expect(!label.isEnabled)
            _ = bar.perform(try #require(label.action), with: label)
            #expect(copy.title == "Copy")
            #expect(copy.image == nil)
            try invokeCommandMenu("Show Icon", in: menu)
            try invokeCommandMenu("Show Label", in: menu)
            #expect(copy.image === image)
            #expect(copy.title.isEmpty)
            #expect(copy.imagePosition == .imageOnly)
            copy.performClick(nil)
            #expect(target.copies == 1)

            let moreMenu = try #require(commandButton("more", in: bar).menu)
            try invokeCommandMenu("Show Label", in: moreMenu)
            try invokeCommandMenu("Show Icon", in: moreMenu)
            #expect(moreMenu.items.first { $0.title == "Remove" }?.isEnabled == false)
            #expect(try commandButton("more", in: bar).title == "More")
            #expect(try !commandButton("more", in: bar).isHidden)
        }
    }

    @Test func customizationSubmenusExposePresentationForHiddenAndDisabledCommands() throws {
        try withCommandBarDefaults { defaults, _ in
            let bar = makeCommandBar(defaults: defaults, target: CommandBarActionRecorder(), width: 40)
            try invokeCommandMenu("Remove", in: try #require(commandButton("copy", in: bar).menu))
            bar.update(hasLocation: false, selectionCount: 0, canPaste: false, isOperating: true)
            let menu = bar.makeCustomizationMenu()
            let presentation = try #require(menu.items.first { $0.title == "Presentation" }?.submenu)
            #expect(presentation.items.map(\.title) == FilesCommandBar.CommandID.allCases.map(\.title))
            let copyOptions = try #require(presentation.items.first { $0.title == "Copy" }?.submenu)
            #expect(copyOptions.items.map(\.title) == ["Show Icon", "Show Label"])
            try invokeCommandMenu("Show Label", in: copyOptions)
            try invokeCommandMenu("Show Icon", in: copyOptions)
            #expect(try commandButton("copy", in: bar).title == "Copy")
            #expect(try commandButton("copy", in: bar).isHidden)
            #expect(defaults.stringArray(forKey: "hiddenFileCommandIDs") == ["copy"])
            let selectionOptions = try #require(presentation.items.first { $0.title == "Selection" }?.submenu)
            try invokeCommandMenu("Show Label", in: selectionOptions)
            #expect(try !commandButton("selection", in: bar).isEnabled)
            #expect(bar.overflowMenu.items.first { $0.title == "Selection" }?.isEnabled == false)
        }
    }

    @Test func presentationReloadRepairsBlankTargetsAndPreservesUnknownSettings() throws {
        try withCommandBarDefaults { defaults, suite in
            let future: [String: Any] = ["showIcon": false, "showLabel": false, "payload": ["version": 2]]
            defaults.set([
                "copy": ["showIcon": false, "showLabel": false, "futureOption": "keep"] as [String: Any],
                "new": ["showIcon": false, "showLabel": false],
                "preview": ["showIcon": "invalid", "showLabel": true] as [String: Any],
                "dual-pane": ["showIcon": false, "showLabel": true],
                "future-command": future,
                "opaque-future-setting": ["retain", "verbatim"]
            ] as [String: Any], forKey: "fileCommandPresentation")
            defaults.set("other-window-value", forKey: "unrelatedSetting")
            let target = CommandBarActionRecorder()
            let bar = makeCommandBar(defaults: defaults, target: target)
            let saved = try #require(defaults.dictionary(forKey: "fileCommandPresentation"))
            let copy = try #require(saved["copy"] as? [String: Any])
            #expect(copy["showIcon"] as? Bool == true)
            #expect(copy["showLabel"] as? Bool == false)
            #expect(copy["futureOption"] as? String == "keep")
            #expect(saved["new"] as? [String: Bool] == ["showIcon": true, "showLabel": true])
            #expect(saved["preview"] as? [String: Bool] == ["showIcon": true, "showLabel": true])
            #expect((try #require(saved["future-command"] as? [String: Any]) as NSDictionary).isEqual(to: future))
            #expect(saved["opaque-future-setting"] as? [String] == ["retain", "verbatim"])
            #expect(defaults.string(forKey: "unrelatedSetting") == "other-window-value")
            #expect(try commandButton("new", in: bar).title == "New")
            #expect(try commandButton("copy", in: bar).image != nil)
            #expect(try commandButton("dual-pane", in: bar).title == "Dual Pane")
            #expect(try commandButton("dual-pane", in: bar).image == nil)
            let reloaded = makeCommandBar(defaults: try #require(UserDefaults(suiteName: suite)), target: target)
            #expect(try commandButton("dual-pane", in: reloaded).imagePosition == .noImage)
            #expect(try commandButton("dual-pane", in: reloaded).accessibilityLabel() == "Dual Pane")
            #expect(!commandBarButtons(in: reloaded).contains { $0.identifier?.rawValue == "future-command" })
        }
    }

    @Test func malformedPresentationContainerUsesNativeDefaults() throws {
        try withCommandBarDefaults { defaults, _ in
            defaults.set(["copy", "preview"], forKey: "fileCommandPresentation")
            let bar = makeCommandBar(defaults: defaults, target: CommandBarActionRecorder())
            let new = try commandButton("new", in: bar)
            let copy = try commandButton("copy", in: bar)
            #expect(new.title == "New")
            #expect(copy.title.isEmpty)
            #expect(copy.image != nil)
            #expect(defaults.dictionary(forKey: "fileCommandPresentation")?.count == defaultOrder.count)
        }
    }

    @Test func staleWindowActionsMergePresentationWithOrderVisibilityAndUnknownFields() throws {
        try withCommandBarDefaults { defaults, suite in
            let target = CommandBarActionRecorder()
            let first = makeCommandBar(defaults: defaults, target: target)
            let second = makeCommandBar(defaults: try #require(UserDefaults(suiteName: suite)), target: target)
            let staleCopy = try #require(commandButton("copy", in: second).menu)
            let staleIcon = try #require(staleCopy.items.first { $0.title == "Show Icon" })
            let stalePreview = try #require(commandButton("preview", in: first).menu)
            try invokeCommandMenu("Show Label", in: try #require(commandButton("copy", in: first).menu))
            let staleLabel = try #require(commandButton("copy", in: first).menu?.items.first { $0.title == "Show Label" })
            try invokeCommandMenu("Show Label", in: try #require(commandButton("dual-pane", in: first).menu))
            try invokeCommandMenu("Show Icon", in: try #require(commandButton("dual-pane", in: first).menu))
            try invokeCommandMenu("Move Earlier", in: try #require(commandButton("copy", in: first).menu))
            try invokeCommandMenu("Remove", in: try #require(commandButton("preview", in: first).menu))
            let order = try #require(defaults.stringArray(forKey: "fileCommandOrder"))
            var settings = try #require(defaults.dictionary(forKey: "fileCommandPresentation"))
            var copy = try #require(settings["copy"] as? [String: Any])
            copy["futureField"] = "retain"
            settings["copy"] = copy
            settings["future-command"] = ["futureField": 3]
            defaults.set(settings, forKey: "fileCommandPresentation")
            _ = second.perform(try #require(staleIcon.action), with: staleIcon)
            #expect(try commandButton("copy", in: second).title == "Copy")
            #expect(try commandButton("copy", in: second).image == nil)
            #expect(try commandButton("dual-pane", in: second).image == nil)
            #expect(try commandButton("dual-pane", in: second).title == "Dual Pane")
            #expect(try commandButton("preview", in: second).isHidden)
            #expect(defaults.stringArray(forKey: "fileCommandOrder") == order)
            #expect(defaults.stringArray(forKey: "hiddenFileCommandIDs") == ["preview"])
            _ = first.perform(try #require(staleLabel.action), with: staleLabel)
            #expect(try commandButton("copy", in: first).title == "Copy")
            #expect(try commandButton("copy", in: first).image == nil)
            try invokeCommandMenu("Move Earlier", in: stalePreview)
            first.update(hasLocation: true, selectionCount: 1, canPaste: true, isOperating: false)
            #expect(try commandButton("copy", in: first).image == nil)
            #expect(try commandButton("copy", in: first).title == "Copy")
            let saved = try #require(defaults.dictionary(forKey: "fileCommandPresentation"))
            #expect((saved["copy"] as? [String: Any])?["futureField"] as? String == "retain")
            #expect(saved["future-command"] as? [String: Int] == ["futureField": 3])
            let reloaded = makeCommandBar(defaults: defaults, target: target)
            #expect(try commandButton("copy", in: reloaded).imagePosition == .noImage)
            #expect(try commandButton("preview", in: reloaded).isHidden)
        }
    }

    @Test func resetFromStaleWindowRestoresKnownDefaultsAndKeepsUnknownPresentation() throws {
        try withCommandBarDefaults { defaults, suite in
            let target = CommandBarActionRecorder()
            let first = makeCommandBar(defaults: defaults, target: target)
            let second = makeCommandBar(defaults: try #require(UserDefaults(suiteName: suite)), target: target)
            let staleReset = second.makeCustomizationMenu()
            let reset = try #require(staleReset.items.first { $0.title == "Restore Default Commands" })
            try invokeCommandMenu("Show Label", in: try #require(commandButton("new", in: first).menu))
            try invokeCommandMenu("Show Label", in: try #require(commandButton("preview", in: first).menu))
            try invokeCommandMenu("Show Icon", in: try #require(commandButton("preview", in: first).menu))
            try invokeCommandMenu("Move Earlier", in: try #require(commandButton("copy", in: first).menu))
            try invokeCommandMenu("Remove", in: try #require(commandButton("copy", in: first).menu))
            var settings = try #require(defaults.dictionary(forKey: "fileCommandPresentation"))
            settings["future-command"] = ["opaque": true]
            var preview = try #require(settings["preview"] as? [String: Any])
            preview["futureField"] = "retain"
            settings["preview"] = preview
            defaults.set(settings, forKey: "fileCommandPresentation")
            _ = second.perform(try #require(reset.action), with: reset)
            #expect(defaults.stringArray(forKey: "fileCommandOrder") == defaultOrder)
            #expect(defaults.stringArray(forKey: "hiddenFileCommandIDs") == [])
            let reloaded = makeCommandBar(defaults: defaults, target: target)
            for id in FilesCommandBar.CommandID.allCases {
                let button = try commandButton(id.rawValue, in: reloaded)
                #expect(!button.isHidden)
                #expect(button.image != nil)
                #expect(button.title == (id == .new ? "New" : ""))
            }
            let saved = try #require(defaults.dictionary(forKey: "fileCommandPresentation"))
            #expect(saved["future-command"] as? [String: Bool] == ["opaque": true])
            #expect((saved["preview"] as? [String: Any])?["futureField"] as? String == "retain")
        }
    }

    @Test func fittingWidthsAndOverflowRetainReadableTitlesConfiguredIconsAndDisabledState() throws {
        try withCommandBarDefaults { defaults, _ in
            let target = CommandBarActionRecorder()
            let bar = makeCommandBar(defaults: defaults, target: target)
            let dualPane = try commandButton("dual-pane", in: bar)
            let iconWidth = dualPane.frame.width
            let baseIDs = ["selection", "sort", "filter", "layout", "preview", "dual-pane", "more"]
            let baseIconWidth = try baseIDs.reduce(CGFloat.zero) { width, id in
                width + max(32, ceil(try commandButton(id, in: bar).fittingSize.width))
            }
            let overflowWidth = max(32, ceil(try commandButton("command-overflow", in: bar).fittingSize.width))
            let baseOnlyWidth = 16 + 12 + baseIconWidth + overflowWidth + CGFloat(baseIDs.count) * 4
            try invokeCommandMenu("Show Label", in: try #require(dualPane.menu))
            #expect(dualPane.frame.width > iconWidth)
            #expect(dualPane.frame.width >= ceil(dualPane.fittingSize.width))
            bar.frame.size.width = baseOnlyWidth
            bar.update(hasLocation: true, selectionCount: 1, canPaste: true, isOperating: false)
            #expect(dualPane.isHidden)
            #expect(bar.overflowMenu.items.first { $0.representedObject as? String == "dual-pane" }?.title == "Dual Pane")
            #expect(try !commandButton("more", in: bar).isHidden)
            bar.frame.size.width = 1200
            bar.update(hasLocation: true, selectionCount: 1, canPaste: true, isOperating: false)
            try invokeCommandMenu("Show Label", in: try #require(commandButton("copy", in: bar).menu))
            try invokeCommandMenu("Show Icon", in: try #require(commandButton("copy", in: bar).menu))
            let renderedCopy = try commandButton("copy", in: bar)
            #expect(renderedCopy.image == nil)
            try invokeCommandMenu("Remove", in: try #require(commandButton("trash", in: bar).menu))
            for button in commandBarButtons(in: bar) where !button.isHidden {
                #expect(button.frame.width >= max(32, ceil(button.fittingSize.width)))
            }
            let wideOrder = bar.makeCustomizationMenu().items.compactMap { $0.representedObject as? String }
            bar.frame.size.width = 40
            bar.update(hasLocation: true, selectionCount: 1, canPaste: false, isOperating: true)
            #expect(renderedCopy.image == nil)
            bar.menuNeedsUpdate(bar.overflowMenu)
            let overflowIDs = bar.overflowMenu.items.compactMap { $0.representedObject as? String }
            #expect(overflowIDs == wideOrder.filter { $0 != "trash" } + ["more"])
            let copy = try #require(bar.overflowMenu.items.first { $0.representedObject as? String == "copy" })
            #expect(copy.title == "Copy")
            if #available(macOS 27.0, *) { #expect(copy.preferredImageVisibility == .hidden) }
            else { #expect(copy.image == nil) }
            #expect(copy.isEnabled)
            let overflowDualPane = try #require(bar.overflowMenu.items.first { $0.representedObject as? String == "dual-pane" })
            #expect(overflowDualPane.title == "Dual Pane")
            #expect(overflowDualPane.image === dualPane.image)
            if #available(macOS 27.0, *) { #expect(overflowDualPane.preferredImageVisibility == .visible) }
            for id in ["new", "cut", "paste", "rename"] {
                #expect(bar.overflowMenu.items.first { $0.representedObject as? String == id }?.isEnabled == false)
            }
            target.rejectCopy = true
            bar.menuNeedsUpdate(bar.overflowMenu)
            #expect(copy.isEnabled == false)
            #expect(try commandButton("copy", in: bar).accessibilityLabel() == "Copy")
            #expect(try commandButton("command-overflow", in: bar).accessibilityLabel() == "More Commands")
        }
    }
}
