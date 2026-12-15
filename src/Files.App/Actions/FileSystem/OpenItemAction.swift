// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct OpenItemAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var folders: any IFoldersSettingsService { ioc.getRequiredService(IFoldersSettingsService.self) }

    private var tabs: any IMultitaskingContext { ioc.getRequiredService(IMultitaskingContext.self) }

    var label: String { "Open".getLocalizedResource() }

    var description: String { "OpenItemDescription".getLocalizedFormatResource(content.selectedItems.count) }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.OpenFile") }

    var hotKey: HotKey { HotKey(.o, .ctrl) }

    var isExecutable: Bool {
        content.shellPage != nil && content.hasSelection
            && (content.pageType != .ftp || content.selectedItems.allSatisfy(\.isFolder))
            && content.selectedItems.allSatisfy { $0.archiveEntry?.entry.isEncrypted != true }
    }

    static func openFile(_ path: String) throws {
        let url = path.hasPrefix("/") ? URL(fileURLWithPath: path) : URL(string: path)
        guard let url, NSWorkspace.shared.open(url) else { throw CocoaError(.fileReadUnknown) }
    }

    // macOS: WinUI item navigation and Launcher -> the active pane, tab controller and NSWorkspace.
    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let items = content.selectedItems
        for item in items {
            let targetPath = (item as? any IShortcutItem)?.targetPath
            let path = try targetPath ?? item.getRequiredPath()
            if (item.isFolder && !item.isPackage) || (item.archiveEntry == nil && ZipStorageFolder(path: path) != nil) {
                if folders.openFoldersInNewTab, let tabBar = tabs.control {
                    await tabBar.addNewTab(path, select: false)
                } else {
                    page.navigateToPath(path)
                }
            } else if let archive = item.archiveEntry?.location {
                let file = try await archive.materialize()
                do {
                    try Task.checkCancellation()
                    // Launch Services hands the path to another process after open returns.
                    try Self.openFile(file.url.path)
                } catch {
                    file.discard()
                    throw error
                }
            } else {
                try Self.openFile(path)
            }
        }
    }
}

struct OpenParentFolderAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "BaseLayoutItemContextFlyoutOpenParentFolderText".getLocalizedResource() }

    var description: String { "OpenParentFolderDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph("\u{E197}") }

    var isExecutable: Bool {
        content.shellPage != nil && content.hasSelection && content.pageType == .searchResults
    }

    // macOS: WinUI navigation arguments with selected paths -> shell navigation and selection.
    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage, let path = content.selectedItem?.itemPath else { return }
        page.navigateToPath(URL(fileURLWithPath: path).deletingLastPathComponent().path)
        await page.selectItem(path)
    }
}

struct OpenItemWithApplicationPickerAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "OpenWith".getLocalizedResource() }

    var description: String { "OpenItemWithApplicationPickerDescription".getLocalizedFormatResource(content.selectedItems.count) }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.OpenWith") }

    // macOS: upstream allows one item; Launch Services opens several in one application, as Finder's Open With does.
    var isExecutable: Bool {
        ![.recycleBin, .zipFolder].contains(content.pageType) && content.hasSelection && content.selectedItems.allSatisfy {
            (!$0.isFolder && !$0.isShortcut && (!$0.isExecutable || $0.isScriptFile)) || ($0.isFolder && $0.isArchive)
        }
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(NavigationHelpers.self) }

    func executeAsync(_ parameter: Any?) async throws {
        let service = try ioc.getCommandService(NavigationHelpers.self)
        try await service.openSelectedItemsAsync(content.selectedItems.compactMap(\.itemPath), withApplicationPicker: true)
    }
}
