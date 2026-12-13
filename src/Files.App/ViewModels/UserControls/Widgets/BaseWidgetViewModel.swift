// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesShared

@MainActor
class BaseWidgetViewModel: NSObject, IWidgetViewModel {
    weak var shell: BaseShellPage?
    let changed = PassthroughSubject<Void, Never>()
    let settings = Ioc.default.getRequiredService(IGeneralSettingsService.self)
    let commands = Ioc.default.getRequiredService(ICommandManager.self)
    let quickAccess = Ioc.default.getRequiredService(IQuickAccessService.self)
    private let home = Ioc.default.getRequiredService(IHomePageContext.self)

    init(shell: BaseShellPage) {
        self.shell = shell
    }

    func refreshWidgetAsync() async {}

    func navigateToPath(_ path: String, isFolder: Bool, inNewTab: Bool = false) {
        activatePane()
        // macOS: WinUI shell navigation and Launcher -> the originating IShellPage for folders and NSWorkspace for files.
        if isFolder {
            // macOS: Ctrl-click -> Command-click, alongside the same middle-click gesture.
            let commandClick = NSApp.currentEvent.map {
                ($0.type == .leftMouseDown || $0.type == .leftMouseUp) && $0.modifierFlags.contains(.command)
            } ?? false
            if inNewTab || commandClick {
                let tabs = Ioc.default.getRequiredService(IMultitaskingContext.self).control
                Task { _ = await tabs?.addNewTab(path, select: false) }
            } else {
                shell?.navigateToPath(path)
            }
        } else {
            do { try OpenItemAction.openFile(path) }
            catch { showError(error) }
        }
    }

    func activatePane() {
        if let shell { shell.owner?.activate(shell) }
    }

    // macOS: FastContextFlyout and shell extensions -> native menus with the available Home commands.
    func buildItemContextMenu(_ item: WidgetCardItem, isFolder: Bool, allowsTerminal: Bool = false,
                              allowsCopy: Bool = true, allowsFileProperties: Bool = true) -> NSMenu {
        activatePane()
        let menu = NSMenu()
        guard let path = item.path else { return menu }
        let url = URL(fileURLWithPath: path, isDirectory: isFolder)

        let previous = home.rightClickedItem
        let previousMenu = home.itemContextFlyoutMenu
        home.rightClickedItem = item
        home.itemContextFlyoutMenu = menu
        defer {
            home.rightClickedItem = previous
            home.itemContextFlyoutMenu = previousMenu
        }

        if isFolder {
            if settings.showOpenInNewTab { addCommand(.openInNewTabFromHome, item: item, to: menu) }
            if settings.showOpenInNewWindow { addCommand(.openInNewWindowFromHome, item: item, to: menu) }
            if settings.showOpenInNewPane {
                if commands.openInNewPaneFromHome.isExecutable {
                    let paneMenu = NSMenu()
                    addCommand(.openInNewPaneFromHome, item: item, to: paneMenu, title: "SplitPaneVertically",
                               parameter: ShellPaneArrangement.vertical)
                    addCommand(.openInNewPaneFromHome, item: item, to: paneMenu, title: "SplitPaneHorizontally",
                               parameter: ShellPaneArrangement.horizontal)
                    let pane = menu.addItem(withTitle: "OpenInNewPane".getLocalizedResource(), action: nil, keyEquivalent: "")
                    pane.submenu = paneMenu
                }
                addCommand(.openInOtherPaneFromHome, item: item, to: menu)
            }
        }
        if allowsCopy { addCommand(.copyItemFromHome, item: item, to: menu) }
        if isFolder || allowsFileProperties {
            addMenuItem("Properties", to: menu) { [weak self] in self?.showProperties(url) }
        }
        if isFolder, settings.showPinToSideBar {
            let pinned = quickAccess.isItemPinned(path)
            addMenuItem(pinned ? "UnpinFolderFromSidebar" : "PinFolderToSidebar", to: menu) { [weak self] in
                guard let self else { return }
                Task {
                    do {
                        if pinned { try await quickAccess.unpinFromSidebarAsync([path]) }
                        else { try await quickAccess.pinToSidebarAsync([path]) }
                    } catch { showError(error) }
                }
            }
        }
        if !isFolder {
            // macOS: the shell's Open With handlers -> Launch Services applications for the URL.
            let applications = NSWorkspace.shared.urlsForApplications(toOpen: url)
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            if !applications.isEmpty {
                let openWith = NSMenu()
                for app in applications {
                    appendItem(app.deletingPathExtension().lastPathComponent, to: openWith) { [weak self] in
                        Task {
                            do {
                                _ = try await NSWorkspace.shared.open([url], withApplicationAt: app,
                                                                      configuration: NSWorkspace.OpenConfiguration())
                            } catch { self?.showError(error) }
                        }
                    }
                }
                menu.addItem(withTitle: "OpenWith".getLocalizedResource(), action: nil, keyEquivalent: "").submenu = openWith
            }
            addMenuItem("OpenFileLocation", to: menu) { [weak self] in
                guard let shell = self?.shell else { return }
                Task {
                    await shell.updatePathUIToWorkingDirectoryAsync(url.deletingLastPathComponent().path,
                                                                     singleItemOverride: path)
                }
            }
        }
        if allowsTerminal, settings.showOpenTerminal, commands.openTerminalFromHome.isExecutable {
            menu.addItem(.separator())
            addCommand(.openTerminalFromHome, item: item, to: menu)
        }
        return menu
    }

    func addMenuItem(_ resource: String, to menu: NSMenu, perform: @escaping () -> Void) {
        appendItem(resource.getLocalizedResource(), to: menu, perform: perform)
    }

    private func appendItem(_ title: String, to menu: NSMenu, perform: @escaping () -> Void) {
        let item = menu.addItem(withTitle: title, action: #selector(runMenuItem(_:)), keyEquivalent: "")
        item.target = self
        item.representedObject = perform
    }

    @objc private func runMenuItem(_ sender: NSMenuItem) {
        activatePane()
        (sender.representedObject as? () -> Void)?()
    }

    private func addCommand(_ code: CommandCodes, item: WidgetCardItem, to menu: NSMenu,
                            title: String? = nil, parameter: Any? = nil) {
        let command = commands[code]
        guard command.isExecutable else { return }
        appendItem(title?.getLocalizedResource() ?? command.label, to: menu) { [weak self] in
            guard let self else { return }
            Task {
                home.rightClickedItem = item
                defer { if home.rightClickedItem === item { home.rightClickedItem = nil } }
                do { if command.isExecutable { try await command.executeAsync(parameter) } }
                catch { showError(error) }
            }
        }
    }

    private func showProperties(_ url: URL) {
        guard let window = shell?.window else { return }
        do {
            // macOS: the Files properties window -> a native sheet with filesystem metadata.
            let values = try url.resourceValues(forKeys: [.localizedNameKey, .localizedTypeDescriptionKey, .fileSizeKey])
            let alert = NSAlert()
            alert.messageText = values.localizedName ?? url.lastPathComponent
            alert.icon = NSWorkspace.shared.icon(forFile: url.path)
            var details = [url.path]
            if let type = values.localizedTypeDescription { details.append(type) }
            if !url.hasDirectoryPath, let size = values.fileSize {
                details.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
            }
            alert.informativeText = details.joined(separator: "\n")
            alert.addButton(withTitle: "OK".getLocalizedResource())
            alert.beginSheetModal(for: window)
        } catch { showError(error) }
    }

    func showError(_ error: Error) {
        if let window = shell?.window { _ = window.presentError(error) }
    }

    func logRefreshError(_ error: Error) {
        if !(error is CancellationError) {
            FileLoggerProvider().createLogger("Home").warning("Could not refresh a widget: \(error.localizedDescription)")
        }
    }
}
