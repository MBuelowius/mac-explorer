// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import FilesAppControls
import FilesStorage

@MainActor
final class NavigationToolbarViewModel {
    struct OmnibarCommandPaletteModeSuggestionModel: IOmnibarTextMemberPathProvider {
        let command: any IRichCommand
        let label: String
        func getTextMemberPath(_ memberPath: String) -> String? { label }
    }

    private let commands = Ioc.default.getRequiredService(ICommandManager.self)
    private let folders = Ioc.default.getRequiredService(IFoldersSettingsService.self)
    weak var shellPage: BaseShellPage?
    var pathControlDisplayText: String { shellPage?.shellViewModel.location.path ?? "Home" }

    // macOS: WinUI drive-letter path components -> POSIX roots and incremental file URL paths.
    static func pathBoxItems(for path: String) -> [PathBoxItem] {
        if var address = FTPAddress(path) {
            var items = [PathBoxItem(title: address.name, path: address.path)]
            while let parent = address.parent {
                items.append(.init(title: parent.name, path: parent.path))
                address = parent
            }
            return items.reversed()
        }
        guard path.hasPrefix("/") else {
            return [PathBoxItem(title: path.getLocalizedResource(), path: path)]
        }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        let paths = url.pathComponents.dropFirst()
        var parent = URL(fileURLWithPath: "/", isDirectory: true)
        var items = [PathBoxItem(title: "/", path: "/")]
        for component in paths {
            parent.append(path: component, directoryHint: .isDirectory)
            items.append(.init(title: component, path: parent.path))
        }
        return items
    }

    var breadcrumbs: [PathBoxItem] {
        let path = pathControlDisplayText
        if let page = shellPage, page.pageType == .recycleBin {
            return [.init(title: "MacOS.Trash".getLocalizedResource(), path: path)]
        }
        if path.hasPrefix("tag:") {
            let uid = String(path.dropFirst(4))
            // macOS: a tag path may name a Finder tag outside settings, so look it up without getTagById's repair write.
            let tag = Ioc.default.getRequiredService(IFileTagsSettingsService.self).fileTagList.first { $0.uid == uid }
            return [.init(title: tag?.name ?? uid, path: path)]
        }
        return Self.pathBoxItems(for: path)
    }

    func commandSuggestions(for query: String) -> [OmnibarCommandPaletteModeSuggestionModel] {
        commands.all.filter {
            $0.isExecutable && (query.isEmpty || $0.label.localizedStandardContains(query) || $0.description.localizedStandardContains(query))
        }.map { .init(command: $0, label: $0.label) }
    }

    func pathSuggestions(for text: String) async -> [String] {
        if text.hasPrefix("@") {
            let query = String(text.dropFirst())
            return (folders.folderAliases ?? []).filter {
                query.isEmpty || $0.name.localizedStandardContains(query)
            }.map { "@" + $0.name }
        }
        if FTPAddress.matches(text) {
            guard let page = shellPage, let address = FTPAddress(text), address.credentials == nil else { return [] }
            let completeFolder = text.hasSuffix("/")
            let parent = completeFolder ? address : address.parent
            guard parent?.path == page.shellViewModel.location.path else { return [] }
            let prefix = address.name
            return Array(page.listedItems.lazy.filter {
                $0.isFolder && (completeFolder || $0.itemNameRaw?.localizedStandardContains(prefix) == true)
            }.compactMap(\.itemPath).prefix(100))
        }
        guard !text.isEmpty, let url = URL.navigationURL(text, relativeTo: shellPage?.workingDirectory) else { return [] }
        let hasTrailingSlash = text.hasSuffix("/")
        let parent = hasTrailingSlash ? url : url.deletingLastPathComponent()
        let prefix = hasTrailingSlash ? "" : url.lastPathComponent
        return await Self.suggestedPaths(parent.path, prefix: prefix, showHidden: folders.showHiddenItems && folders.showDotFiles)
    }

    func children(of path: String) -> [String] {
        Self.children(path, prefix: "", foldersOnly: true, showHidden: folders.showHiddenItems && folders.showDotFiles)
    }

    @concurrent
    private static func suggestedPaths(_ path: String, prefix: String, showHidden: Bool) async -> [String] {
        children(path, prefix: prefix, foldersOnly: false, showHidden: showHidden)
    }

    private static nonisolated func children(_ path: String, prefix: String, foldersOnly: Bool, showHidden: Bool) -> [String] {
        let url = URL(fileURLWithPath: path, isDirectory: true)
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        let options: FileManager.DirectoryEnumerationOptions = showHidden ? [] : [.skipsHiddenFiles]
        let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: options)) ?? []
        return Array(children.filter {
            (prefix.isEmpty || $0.lastPathComponent.localizedStandardContains(prefix)) &&
            (!foldersOnly || (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true)
        }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }.prefix(100).map(\.path))
    }

    func submitPath(_ text: String) async {
        guard let page = shellPage else { return }
        var input = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if input.hasPrefix("@") {
            let alias = String(input.dropFirst())
            guard let match = folders.folderAliases?.first(where: { $0.name.caseInsensitiveCompare(alias) == .orderedSame }) else { return }
            input = match.path
        }
        if ["Home", "Home".getLocalizedResource(), "Network", "Settings", "ReleaseNotes"].contains(input) {
            page.navigateToPath(input)
        } else if FTPAddress.matches(input) {
            guard let address = FTPAddress(input) else {
                _ = page.window?.presentError(CocoaError(.fileReadInvalidFileName))
                return
            }
            let destination = (page as? ColumnShellPage)?.parentShellPageInstance ?? page
            destination.shellViewModel.navigateToFTP(address)
            destination.owner?.focusActivePane()
            await destination.requestFTPCredentialsIfNeeded()
            return
        } else if let url = URL(string: input), ["smb", "afp", "nfs"].contains(url.scheme?.lowercased() ?? "") {
            // macOS: UNC network path entry -> NSWorkspace's mount and authentication flow for network URLs.
            do { try OpenItemAction.openFile(input) }
            catch { _ = page.window?.presentError(error) }
        } else if let url = URL.navigationURL(input, relativeTo: page.pageType == .zipFolder ? page.shellViewModel.location.path : page.workingDirectory) {
            if ZipStorageFolder(path: url.path) != nil {
                page.navigateToPath(url.path)
                page.owner?.focusActivePane()
                return
            }
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                _ = page.window?.presentError(CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path]))
                return
            }
            if isDirectory.boolValue, (try? url.resourceValues(forKeys: [.isPackageKey]).isPackage) != true {
                page.navigateToPath(url.path)
            } else {
                do { try OpenItemAction.openFile(url.path) }
                catch { _ = page.window?.presentError(error) }
            }
        }
        page.owner?.focusActivePane()
    }
}
