// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls
import FilesLiveActivity

@MainActor
final class App: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private var mainWindows: [ObjectIdentifier: MainWindow] = [:]
    private static let applicationName = "MacOS.ApplicationName".getLocalizedResource()
    private var commandChanges: AnyCancellable?
    private var liveActivity: AnyObject?

    // macOS: AppKit restores windows between will- and didFinishLaunching, so services and menus exist before the first restored window.
    func applicationWillFinishLaunching(_ notification: Notification) {
        let host = AppLifecycleHelper.configureHost()
        _ = host.getRequiredService(IAppThemeModeService.self)
        let context = host.getRequiredService(IWindowContext.self)
        context.openNewWindowHandler = { [weak self] path in self?.newWindow(path: path) }
        context.openTabInNewWindowHandler = { [weak self] tab, topLeft in
            guard let window = self?.newWindow(path: nil, tab: tab) else { return false }
            window.setFrameTopLeftPoint(topLeft)
            return true
        }
        installMenu(in: NSApplication.shared)
        // macOS: upstream's "Continue where you left off" always restores, so it overrides System Settings "Close windows
        // when quitting an application" for this app, as Safari's "open with all windows" does. AppKit reads it at launch.
        // ponytail: a change to the option takes effect from the next launch.
        UserDefaults.standard.set(host.getRequiredService(IGeneralSettingsService.self).continueLastSessionOnStartUp ? true : nil,
                                  forKey: "NSQuitAlwaysKeepsWindows")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if #available(macOS 27.3, *), Bundle.main.builtInPlugInsURL.map({
            FileManager.default.fileExists(atPath: $0.appendingPathComponent("RefilesLiveActivity.appex").path)
        }) == true {
            liveActivity = FileOperationsLiveActivity(statusCenter: Ioc.default.getRequiredService(StatusCenterViewModel.self))
        }
        // macOS: OnLaunched creates and activates the WinUI window -> the first window opens only when AppKit restored none.
        if mainWindows.isEmpty {
            newWindow(path: nil, restoreSession: true)
        } else if let window = NSApp.mainWindow as? MainWindow ?? NSApp.orderedWindows.lazy.compactMap({ $0 as? MainWindow }).first {
            // A login relaunch leaves the app inactive, so no restored window becomes key: bind the one AppKit restored as main.
            bindContext(to: window)
        }
        if let window = NSApp.mainWindow ?? mainWindows.values.first { FullDiskAccessHelper.requestIfNeeded(in: window) }
    }

    // macOS: upstream redirects a second instance's launch arguments to the running one when OpenTabInExistingInstance is
    // on -> Launch Services hands a folder opened from Finder's Open With, the Dock or `open -a` to this delegate, which
    // opens it as a tab of the front window or, with the option off, in a window of its own.
    func application(_ sender: NSApplication, open urls: [URL]) {
        let existing = Ioc.default.getRequiredService(IGeneralSettingsService.self).openTabInExistingInstance
            ? NSApp.mainWindow as? MainWindow ?? mainWindows.values.first : nil
        // On a launch with a folder, AppKit restores the windows before this call but binds none until didFinishLaunching.
        if let existing { bindContext(to: existing) }
        let tabs = existing.flatMap { _ in Ioc.default.getRequiredService(IMultitaskingContext.self).control }
        if urls.contains(FileOperationActivityState.statusCenterURL) {
            let window = NSApp.mainWindow as? MainWindow ?? mainWindows.values.first ?? newWindow(path: nil)
            window.makeKeyAndOrderFront(nil)
            Task { @MainActor [weak window] in window?.mainPage.showStatusCenter() }
        }
        for url in urls where url.isFileURL && (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            if let tabs { Task { _ = await tabs.addNewTab(url.path, select: true) } } else { newWindow(path: url.path) }
        }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if let window = mainWindows.values.first, !hasVisibleWindows {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else if mainWindows.isEmpty {
            newWindow(path: nil)
        }
        return true
    }

    func applicationWillResignActive(_ notification: Notification) {
        if #available(macOS 27.3, *) {
            (liveActivity as? FileOperationsLiveActivity)?.appWillResignActive()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if #available(macOS 27.3, *), let liveActivity = liveActivity as? FileOperationsLiveActivity, liveActivity.hasActivity {
            Task {
                await liveActivity.stop()
                sender.reply(toApplicationShouldTerminate: true)
            }
            return .terminateLater
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        let context = Ioc.default.getRequiredService(IWindowContext.self)
        (context.window as? MainWindow ?? mainWindows.values.first)?.mainPage.saveSession()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? MainWindow else { return }
        bindContext(to: window)
    }

    private func bindContext(to window: MainWindow) {
        let context = Ioc.default.getRequiredService(IWindowContext.self)
        // macOS: WinUI's retained window context -> keep the last key file window through app deactivation.
        guard context.window !== window else { return }
        context.window = window
        window.mainPage.bindContexts()
        window.mainPage.saveSession()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? MainWindow else { return }
        let context = Ioc.default.getRequiredService(IWindowContext.self)
        if context.window === window || mainWindows.count == 1 { window.mainPage.saveSession() }
        mainWindows.removeValue(forKey: ObjectIdentifier(window))
        if context.window === window {
            context.window = nil
            window.mainPage.unbindContexts()
        }
    }

    @discardableResult
    private func newWindow(path: String?, tab: String? = nil, restoreSession: Bool = false,
                           restoredState: MainPageViewModel.RestorableState? = nil) -> MainWindow {
        // macOS: upstream launches a new instance with the tab as its argument -> a window restoring that one tab.
        let window = MainWindow(initialPath: path, restoreSession: restoreSession,
                                restoredState: restoredState ?? tab.map { .init(tabs: [$0], selectedIndex: 0) })
        // AppKit applies a restored window's saved frame and order after restoreWindow returns.
        let isRestored = restoredState != nil
        if !isRestored && mainWindows.isEmpty {
            // macOS: WindowEx persists window placement -> AppKit saves the first window's frame by name.
            window.setFrameUsingName("MainWindow")
            window.setFrameAutosaveName("MainWindow")
        } else if !isRestored, let previous = NSApp.keyWindow as? MainWindow {
            window.cascadeTopLeft(from: NSPoint(x: previous.frame.minX, y: previous.frame.maxY))
        }
        mainWindows[ObjectIdentifier(window)] = window
        window.delegate = self
        if !isRestored { window.makeKeyAndOrderFront(nil) }
        // macOS: WinUI binds the window context at creation; an AppKit window opened while the app is inactive is not key yet.
        if !isRestored && Ioc.default.getRequiredService(IWindowContext.self).window == nil { bindContext(to: window) }
        return window
    }

    @objc private func showAbout(_ sender: Any?) {
        // macOS: Files credits live in the About settings page -> AppKit's standard About panel.
        NSApplication.shared.orderFrontStandardAboutPanel(options: [
            .applicationName: Self.applicationName,
            .credits: NSAttributedString(string: "MacOS.AboutCredits".getLocalizedResource())
        ])
    }

    static func execute(_ command: any IRichCommand, in window: NSWindow?, parameter: Any? = nil,
                        prepare: (() -> (() -> Void))? = nil) {
        guard prepare != nil || command.isExecutable else { return }
        let context = Ioc.default.getRequiredService(IWindowContext.self)
        let origin = window ?? NSApp.keyWindow ?? context.window
        let requiresWindow = origin != nil
        Task { @MainActor [weak origin] in
            if requiresWindow {
                guard let origin else { return }
                // macOS: Actions read the shared contexts of the window that owns them.
                guard origin === (origin is MainWindow ? context.window : NSApp.keyWindow) else { return }
            }
            let clearContext = prepare?()
            defer { clearContext?() }
            guard command.isExecutable else { return }
            do { try await command.executeAsync(parameter) }
            catch {
                if let origin { _ = origin.presentError(error) }
                else { _ = NSApp.presentError(error) }
            }
        }
    }

    struct MenuCommand {
        let command: any IRichCommand
        let prepare: (() -> (() -> Void))?
    }

    /// `.none` in `codes` marks a group boundary and becomes one separator.
    static func commandMenu(_ codes: [CommandCodes], title: String = "", prepare: (() -> (() -> Void))? = nil,
                            ioc: Ioc = .default) -> NSMenu {
        let menu = NSMenu(title: title)
        addCommands(codes, to: menu, prepare: prepare, ioc: ioc)
        if menu.items.last?.isSeparatorItem == true { menu.removeItem(at: menu.numberOfItems - 1) }
        return menu
    }

    private static func addCommands(_ codes: [CommandCodes], to menu: NSMenu, prepare: (() -> (() -> Void))? = nil, ioc: Ioc) {
        for code in codes {
            if code != .none {
                menu.addItem(commandMenuItem(code, prepare: prepare, ioc: ioc))
            } else if menu.items.last.map({ !$0.isSeparatorItem }) == true {
                menu.addItem(.separator())
            }
        }
    }

    private static func commandMenuItem(_ code: CommandCodes, prepare: (() -> (() -> Void))?, ioc: Ioc) -> NSMenuItem {
        let commands = ioc.getRequiredService(IModifiableCommandManager.self)
        let command = commands[code]
        let item = NSMenuItem(title: command.menuLabel, action: #selector(runMenuCommand(_:)), keyEquivalent: "")
        item.target = NSApp?.delegate
        item.representedObject = MenuCommand(command: command, prepare: prepare)
        item.setVisibleImage(command.glyph.menuImage())
        configure(item, for: command)
        return item
    }

    // macOS: AppKit keeps a submenu's parent enabled; this one greys out when none of its commands can run.
    private final class CommandSubmenuItem: NSMenuItem {
        override var isEnabled: Bool {
            get {
                // AppKit reads menu state on the main thread only.
                nonisolated(unsafe) let items = submenu?.items ?? []
                return MainActor.assumeIsolated {
                    items.contains {
                        ($0.representedObject as? MenuCommand)?.command.isExecutable == true || ($0 as? CommandSubmenuItem)?.isEnabled == true
                    }
                }
            }
            set {}
        }
    }

    private static func submenuItem(_ resource: String, glyph: String? = nil, _ codes: [CommandCodes], ioc: Ioc) -> NSMenuItem {
        let title = resource.getLocalizedResource()
        let item = CommandSubmenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = commandMenu(codes, title: title, ioc: ioc)
        item.setVisibleImage(glyph.flatMap { RichGlyph(themedIconStyle: "App.ThemedIcons.\($0)").menuImage() })
        return item
    }

    private static func configure(_ item: NSMenuItem, for command: any IRichCommand) {
        item.title = command.menuLabel
        let key = command.menuKeyEquivalent
        item.keyEquivalent = key.key
        item.keyEquivalentModifierMask = key.modifierMask
        item.state = command.isOn ? .on : .off
        item.toolTip = command.description
    }

    @objc private func runMenuCommand(_ sender: NSMenuItem) {
        if let entry = sender.representedObject as? MenuCommand {
            Self.execute(entry.command, in: NSApp.keyWindow, prepare: entry.prepare)
        }
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let command = (menuItem.representedObject as? MenuCommand)?.command else { return true }
        Self.configure(menuItem, for: command)
        if let event = NSApp.currentEvent, event.type == .keyDown,
           NSApp.keyWindow?.firstResponder is NSTextView,
           // macOS: Command-arrow and Command-Backspace move and delete text; leave them to the field editor.
           !event.modifierFlags.contains(.command)
            || [Keys.left, .right, .up, .down, .back, .delete].contains(HotKeyHelpers.hotKey(for: event)?.key ?? .none) {
            return false
        }
        return command.isExecutable
    }

    private func installMenu(in application: NSApplication) {
        let menus = Self.makeMenuBar()
        application.mainMenu = menus.bar
        application.servicesMenu = menus.services
        application.registerServicesMenuSendTypes([.fileURL], returnTypes: [])
        application.windowsMenu = menus.window
        // macOS: the Help menu gets the system menu search field.
        application.helpMenu = menus.help
        let commands = Ioc.default.getRequiredService(ICommandManager.self)
        commandChanges = commands.propertyChanged.sink { [weak bar = menus.bar] in
            if let bar { Self.updateKeyEquivalents(in: bar) }
        }
    }

    // macOS: WinUI toolbar, context and keyboard commands -> the App, File, Edit, View, Go, Window and Help menus.
    // Items without a target reach the key window and then this delegate through the responder chain.
    static func makeMenuBar(ioc: Ioc = .default) -> (bar: NSMenu, services: NSMenu, window: NSMenu, help: NSMenu) {
        let menuBar = NSMenu()
        let applicationMenu = NSMenu(title: applicationName)
        let file = commandMenu([.newWindow, .newTab], title: "File".getLocalizedResource(), ioc: ioc)
        let edit = NSMenu(title: "Edit".getLocalizedResource())
        let view = commandMenu([
            .toggleSidebar, .toggleToolbar, .toggleFilterHeader, .toggleShelfPane, .toggleDetailsPane, .togglePreviewPane,
            .toggleInfoPane, .toggleDualPane, .none, .toggleShowHiddenItems, .toggleShowFileExtensions, .toggleDotFilesSetting
        ], title: "MacOS.View".getLocalizedResource(), ioc: ioc)
        let go = commandMenu([
            .navigateBack, .navigateForward, .navigateUp, .navigateHome, .none, .editPath, .goToFolderAlias, .refreshItems, .none,
            .openTerminal, .openInIDE, .openRepoInIDE
        ], title: "MacOS.Go".getLocalizedResource(), ioc: ioc)
        go.addItem(submenuItem("Git", glyph: "Git", [.gitClone, .gitInit, .none, .gitFetch, .gitPull, .gitPush, .gitSync], ioc: ioc))
        let window = NSMenu(title: "Window".getLocalizedResource())
        let help = commandMenu([.openHelp, .openReleaseNotes, .none, .openLogFile, .openSettingsFile],
                               title: "Help".getLocalizedResource(), ioc: ioc)
        for menu in [applicationMenu, file, edit, view, go, window, help] {
            let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            menuBar.addItem(item)
        }

        applicationMenu.addItem(withTitle: String(format: "MacOS.AboutApplication".getLocalizedResource(), applicationName),
                                action: #selector(showAbout(_:)), keyEquivalent: "")
        applicationMenu.addItem(.separator())
        addCommands([.openSettings, .none, .emptyRecycleBin, .none], to: applicationMenu, ioc: ioc)
        let services = NSMenu(title: "MacOS.Services".getLocalizedResource())
        applicationMenu.addItem(withTitle: services.title, action: nil, keyEquivalent: "").submenu = services
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(withTitle: String(format: "MacOS.HideApplication".getLocalizedResource(), applicationName),
                                action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        applicationMenu.addItem(withTitle: "MacOS.HideOthers".getLocalizedResource(),
                                action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
            .keyEquivalentModifierMask = [.command, .option]
        applicationMenu.addItem(withTitle: "MacOS.ShowAll".getLocalizedResource(),
                                action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        applicationMenu.addItem(.separator())
        applicationMenu.addItem(withTitle: String(format: "MacOS.QuitApplication".getLocalizedResource(), applicationName),
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        file.addItem(submenuItem("BaseLayoutContextFlyoutNew.Label", glyph: "New.Item",
                                 [.createFolder, .createFile, .createShortcutFromDialog], ioc: ioc))
        addCommands([
            .none, .openItem, .openItemWithApplicationPicker, .openParentFolder, .openFileLocation, .openInNewTab, .openInNewWindow,
            .openInNewPane, .openInOtherPane, .openCurrentFolderInOtherPane, .openAllTagged, .launchPreviewPopup, .none,
            .closeSelectedTab, .closeOtherTabsSelected
        ], to: file, ioc: ioc)
        // macOS: Cmd-Shift-W closes the window, as upstream's Close all tabs (same shortcut) does once the last tab closes.
        file.addItem(withTitle: "MacOS.CloseWindow".getLocalizedResource(), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
            .keyEquivalentModifierMask = [.command, .shift]
        addCommands([
            .reopenClosedTab, .duplicateSelectedTab, .none, .openProperties, .openClassicProperties, .rename, .shareItem,
            .createShortcut, .createFolderWithSelection, .calculateFolderSize, .flattenFolder, .none
        ], to: file, ioc: ioc)
        file.addItem(submenuItem("Compress", glyph: "Zip", [.compressIntoArchive, .compressIntoZip, .compressIntoSevenZip], ioc: ioc))
        file.addItem(submenuItem("Extract", glyph: "Zip", [
            .decompressArchive, .decompressArchiveHereSmart, .decompressArchiveHere, .decompressArchiveToChildFolder
        ], ioc: ioc))
        file.addItem(submenuItem("SetAsBackgroundFlyout", glyph: "SetWallpaper.16",
                                 [.setAsWallpaperBackground, .setAsAppBackground], ioc: ioc))
        addCommands([
            .rotateLeft, .rotateRight, .playAll, .editInNotepad, .installFont, .installCertificate, .none,
            .pinFolderToSidebar, .unpinFolderFromSidebar, .removeTags, .downloadNow, .removeDownload, .none,
            .deleteItem, .deleteItemPermanently, .restoreRecycleBin, .restoreAllRecycleBin
        ], to: file, ioc: ioc)

        // macOS: WinUI editing commands -> AppKit responder-chain items, with file actions on the window.
        let editing: [(String, Selector, String, NSEvent.ModifierFlags, [CommandCodes])] = [
            ("Undo", #selector(MainWindow.undo(_:)), "z", .command, []),
            ("Redo", #selector(MainWindow.redo(_:)), "z", [.command, .shift], [.none]),
            ("Cut", #selector(NSText.cut(_:)), "x", .command, []),
            ("Copy", #selector(NSText.copy(_:)), "c", .command, []),
            ("Paste", #selector(NSText.paste(_:)), "v", .command, [.pasteItemToSelection, .pasteItemAsShortcut, .none]),
            ("SelectAll", #selector(NSText.selectAll(_:)), "a", .command, [.invertSelection, .clearSelection, .toggleSelect, .none])
        ]
        for (resource, action, equivalent, modifiers, following) in editing {
            edit.addItem(withTitle: resource.getLocalizedResource(), action: action, keyEquivalent: equivalent)
                .keyEquivalentModifierMask = modifiers
            addCommands(following, to: edit, ioc: ioc)
        }
        addCommands([.copyItemPath, .copyItemPathWithQuotes, .copyPath, .copyPathWithQuotes, .none, .search], to: edit, ioc: ioc)

        view.addItem(.separator())
        view.addItem(submenuItem("Layout", glyph: "IconLayout.Grid", ToolbarViewModel.layouts + [
            .layoutAdaptive, .none, .layoutIncreaseSize, .layoutDecreaseSize
        ], ioc: ioc))
        view.addItem(submenuItem("SortBy", glyph: "Sorting", [
            .sortByName, .sortByDateModified, .sortByDateCreated, .sortByType, .sortBySize, .sortBySyncStatus, .sortByTag, .sortByPath,
            .sortByOriginalFolder, .sortByDateDeleted, .none, .sortAscending, .sortDescending, .toggleSortDirection, .none,
            .sortFoldersFirst, .sortFilesFirst, .sortFilesAndFoldersTogether
        ], ioc: ioc))
        let group = submenuItem("GroupBy", glyph: "Grouping", [
            .groupByNone, .groupByName, .groupByDateModified, .groupByType, .groupBySize, .groupBySyncStatus, .groupByTag,
            .groupByFolderPath, .groupByOriginalFolder, .groupByDateDeleted
        ], ioc: ioc)
        // Upstream nests the date units under each date, as its context menu does.
        for (resource, codes) in [("DateModifiedLowerCase", [CommandCodes.groupByDateModifiedDay, .groupByDateModifiedMonth, .groupByDateModifiedYear]),
                                  ("DateDeleted", [.groupByDateDeletedDay, .groupByDateDeletedMonth, .groupByDateDeletedYear])] {
            group.submenu?.addItem(submenuItem(resource, codes, ioc: ioc))
        }
        addCommands([.none, .groupByYear, .groupByMonth, .toggleGroupByDateUnit, .none, .groupAscending, .groupDescending,
                     .toggleGroupDirection], to: group.submenu!, ioc: ioc)
        view.addItem(group)
        addCommands([.none, .customizeColumns, .autoFitColumns, .customizeToolbar, .none], to: view, ioc: ioc)
        view.addItem(submenuItem("SettingsAppearanceTheme", [.setDefaultTheme, .setLightTheme, .setDarkTheme, .none, .toggleAppTheme], ioc: ioc))
        // macOS: AppKit adds its own Enter Full Screen item to View, which replaces upstream's Toggle full screen there.
        addCommands([.none, .openCommandPalette], to: view, ioc: ioc)

        window.addItem(withTitle: "MacOS.Minimize".getLocalizedResource(), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        window.addItem(withTitle: "MacOS.Zoom".getLocalizedResource(), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        addCommands([
            .none, .previousTab, .nextTab, .none, .splitPaneVertically, .splitPaneHorizontally, .arrangePanesVertically,
            .arrangePanesHorizontally, .focusOtherPane, .closeActivePane, .none, .toggleCompactOverlay, .enterCompactOverlay,
            .exitCompactOverlay, .none
        ], to: window, ioc: ioc)
        window.addItem(withTitle: "MacOS.BringAllToFront".getLocalizedResource(), action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: "")
        return (menuBar, services, window, help)
    }

    private static func updateKeyEquivalents(in menu: NSMenu) {
        for item in menu.items {
            if let command = (item.representedObject as? MenuCommand)?.command { configure(item, for: command) }
            if let submenu = item.submenu { updateKeyEquivalents(in: submenu) }
        }
    }
}
extension App: NSWindowRestoration {
    static func restoreWindow(withIdentifier identifier: NSUserInterfaceItemIdentifier, state: NSCoder,
                              completionHandler: @escaping (NSWindow?, (any Error)?) -> Void) {
        // macOS: Settings > General > On startup "Continue where you left off" -> AppKit state restoration of every window,
        // kept on quit through NSQuitAlwaysKeepsWindows. With another option, nothing is restored.
        guard Ioc.default.getRequiredService(IGeneralSettingsService.self).continueLastSessionOnStartUp,
              let app = NSApp.delegate as? App, let restoredState = MainPageViewModel.RestorableState(coder: state) else {
            completionHandler(nil, CocoaError(.userCancelled))
            return
        }
        completionHandler(app.newWindow(path: nil, restoredState: restoredState), nil)
    }
}

extension App {
    struct ThemeColors {
        let light: NSColor
        let dark: NSColor
        let highContrast: NSColor

        init(_ light: UInt32, _ dark: UInt32, highContrast: NSColor = .clear) {
            self.light = NSColor(argb: light)
            self.dark = NSColor(argb: dark)
            self.highContrast = highContrast
        }

        func color(in appearance: NSAppearance) -> NSColor {
            // macOS: WinUI's Light, Dark and HighContrast dictionaries -> AppKit appearance variants and system contrast colors.
            let match = appearance.bestMatch(from: [
                .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua, .aqua, .darkAqua
            ])
            switch match {
            case .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua:
                return highContrast
            case .darkAqua:
                return dark
            default:
                return light
            }
        }
    }

    // https://github.com/microsoft/microsoft-ui-xaml/blob/main/controls/dev/CommonStyles/Common_themeresources_any.xaml
    static let themeResources: [String: NSColor] = {
        let micaLayer = ThemeColors(0xB3FFFFFF, 0x733A3A3A)
        let cardSecondary = ThemeColors(0x80F6F6F6, 0x08FFFFFF)
        let attention = ThemeColors(0xFF0070CB, 0xFF50C0FF, highContrast: NSColor(argb: 0xFF50C0FF))
        let window = NSColor.windowBackgroundColor
        let highlight = NSColor.selectedContentBackgroundColor

        let colors: [String: ThemeColors] = [
            "App.Theme.BackgroundBrush": ThemeColors(0, 0),
            "App.Theme.AddressBar.BackgroundBrush": micaLayer,
            "App.Theme.Toolbar.BackgroundBrush": cardSecondary,
            "App.Theme.Sidebar.BackgroundBrush": cardSecondary,
            "App.Theme.FileArea.BackgroundBrush": ThemeColors(0xC0FCFCFC, 0x0DFFFFFF),
            "App.Theme.FileArea.SecondaryBackgroundBrush": cardSecondary,
            "App.Theme.InfoPane.BackgroundBrush": cardSecondary,
            "TabViewItemHeaderBackground": ThemeColors(0x00FFFFFF, 0x00FFFFFF, highContrast: window),
            "TabViewItemHeaderBackgroundSelected": ThemeColors(0xB3FFFFFF, 0x733A3A3A, highContrast: highlight),
            "TabViewItemHeaderBackgroundPressed": ThemeColors(0x06000000, 0x0AFFFFFF, highContrast: highlight),
            "TabViewItemHeaderBackgroundPointerOver": ThemeColors(0x09000000, 0x0FFFFFFF, highContrast: highlight),
            "App.Theme.FillColorAttention": attention,
            "App.Theme.FillColorAttentionBrush": attention,
            "App.Theme.CardBackgroundFillColorTertiaryBrush": ThemeColors(0xFFFFFFFF, 0x12FFFFFF, highContrast: window),
            "CardBackgroundFillColorDefaultBrush": ThemeColors(0xB3FFFFFF, 0x0DFFFFFF, highContrast: window),
            "CardBackgroundFillColorSecondaryBrush": cardSecondary,
            "LayerOnMicaBaseAltFillColorDefaultBrush": micaLayer,
            // ControlElevationBorderBrush is a gradient over ControlStrokeColorDefault; the flat stroke is enough at 1pt.
            "ControlElevationBorderBrush": ThemeColors(0x0F000000, 0x12FFFFFF, highContrast: .separatorColor),
            "SystemFillColorNeutralBackgroundBrush": ThemeColors(0x06000000, 0x08FFFFFF, highContrast: window),
            "App.Theme.IconBaseColor": ThemeColors(0xDB202020, 0xD8F0F0F0, highContrast: .labelColor),
            "App.Theme.IconBaseBrush": ThemeColors(0xDB202020, 0xD8F0F0F0, highContrast: .labelColor),
            "LayerFillColorDefaultBrush": ThemeColors(0x80FFFFFF, 0x4C3A3A3A, highContrast: window),
            "SolidBackgroundFillColorBaseBrush": ThemeColors(0xFFF3F3F3, 0xFF202020, highContrast: window),
            "DividerStrokeColorDefaultBrush": ThemeColors(0x0F000000, 0x15FFFFFF, highContrast: .separatorColor),
            "CardStrokeColorDefaultBrush": ThemeColors(0x0F000000, 0x19000000, highContrast: .separatorColor),
            "TextFillColorSecondaryBrush": ThemeColors(0x9E000000, 0xC5FFFFFF, highContrast: .labelColor)
        ]
        return Dictionary(uniqueKeysWithValues: colors.map { key, colors in
            (key, NSColor(name: NSColor.Name(key)) { appearance in
                colors.color(in: appearance)
            })
        })
    }()

    static func brush(_ name: String) -> NSColor {
        guard let color = themeResources[name] else {
            preconditionFailure("Missing theme resource \(name)")
        }
        return color
    }
}

extension NSView {
    func fill(with child: NSView, insets: NSEdgeInsets = .init()) {
        addSubview(child)
        child.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            child.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.left),
            child.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.right),
            child.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            child.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom)
        ])
    }
}
