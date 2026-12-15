// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Foundation
import FilesStorage

@MainActor
final class TabBarItem {
    private(set) var header: String?
    private(set) var path: String?
    private(set) var themedIcon: String?
    let contentFrame: ShellPanesPage?
    let changed = PassthroughSubject<Void, Never>()
    private var paneChanges: AnyCancellable?
    private var contentChanges: AnyCancellable?

    init(header: String? = nil, path: String? = nil, contentFrame: ShellPanesPage? = nil) {
        self.header = header
        self.path = path
        self.contentFrame = contentFrame
        paneChanges = contentFrame?.propertyChanged.sink { [weak self] _ in self?.bindActivePane() }
        bindActivePane()
    }

    private func bindActivePane() {
        contentChanges = contentFrame?.activePane?.contentChanged.sink { [weak self] in self?.updateHeader() }
        updateHeader()
    }

    private func updateHeader() {
        guard let page = contentFrame?.activePane as? BaseShellPage else { return }
        let location = page.shellViewModel.location
        path = location.path
        switch location.type {
        case .home:
            header = "Home".getLocalizedResource()
            themedIcon = "App.ThemedIcons.Home"
        case .settings:
            header = "Settings".getLocalizedResource()
            themedIcon = "App.ThemedIcons.Settings"
        case .releaseNotes:
            header = "ReleaseNotes".getLocalizedResource()
            themedIcon = "App.ThemedIcons.Info"
        case .recycleBin:
            header = "MacOS.Trash".getLocalizedResource()
            themedIcon = "App.ThemedIcons.RecycleBin"
        case .ftp:
            header = FTPAddress(location.path)?.name
            themedIcon = "App.ThemedIcons.Network"
        case .searchResults:
            header = location.query
            themedIcon = "App.ThemedIcons.Search"
        default:
            if location.path == "Network" {
                header = "Network".getLocalizedResource()
                themedIcon = "App.ThemedIcons.Network"
            } else if location.path.hasPrefix("tag:") {
                let uid = String(location.path.dropFirst(4))
                header = Ioc.default.getRequiredService(IFileTagsSettingsService.self).getTagById(uid)?.name ?? "FileTags".getLocalizedResource()
                themedIcon = "App.ThemedIcons.Tag"
            } else {
                header = FileManager.default.displayName(atPath: location.path)
                themedIcon = "App.ThemedIcons.Folder"
            }
        }
        changed.send()
    }
}
