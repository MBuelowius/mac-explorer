// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import FilesAppControls

@MainActor
final class MainPageViewModel {
    struct TabItem {
        let header: String
        let path: URL
    }

    private let fileManager = FileManager.default
    let appInstances: [TabItem]
    private(set) var tabStripSelectedIndex = 0

    var selectedTabItem: TabItem {
        appInstances[tabStripSelectedIndex]
    }

    var isSidebarPaneOpen = true
    let sidebarWidth: CGFloat = 255

    init() {
        // macOS: Files' Home uses a virtual shell location -> the Home tab displays the user's macOS home path.
        self.appInstances = [
            TabItem(header: "Home".getLocalizedResource(), path: fileManager.homeDirectoryForCurrentUser)
        ]
    }

    func navigateToNumberedTabKeyboardAccelerator(_ number: Int) -> Bool {
        let index = number == 9 ? appInstances.count - 1 : number - 1
        guard appInstances.indices.contains(index) else { return false }
        tabStripSelectedIndex = index
        return true
    }

    var homeSidebarItem: SidebarView.Item {
        SidebarView.Item(
            title: appInstances[0].header,
            symbolName: "house",
            url: fileManager.homeDirectoryForCurrentUser
        )
    }

    var pinnedSidebarItems: [SidebarView.Item] {
        // macOS: Windows Known Folders -> Foundation's user-domain standard directories.
        let folders: [(FileManager.SearchPathDirectory, String, String)] = [
            (.desktopDirectory, "Desktop", "desktopcomputer"),
            (.documentDirectory, "Documents", "doc"),
            (.downloadsDirectory, "Downloads", "arrow.down.circle"),
            (.musicDirectory, "Music", "music.note"),
            (.picturesDirectory, "Pictures", "photo"),
            (.moviesDirectory, "Videos", "film")
        ]
        return folders.compactMap { directory, key, symbol in
            guard let url = fileManager.urls(for: directory, in: .userDomainMask).first else {
                return nil
            }
            return SidebarView.Item(title: key.getLocalizedResource(), symbolName: symbol, url: url)
        }
    }

    var driveSidebarItems: [SidebarView.Item] {
        // macOS: Windows drive enumeration -> mounted volume URLs and the system's localized volume names.
        let volumes = fileManager.mountedVolumeURLs(
            includingResourceValuesForKeys: [.volumeLocalizedNameKey],
            options: [.skipHiddenVolumes]
        ) ?? []
        let items = volumes.map { url in
            let name = (try? url.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName
                ?? fileManager.displayName(atPath: url.path)
            return SidebarView.Item(title: name, symbolName: "externaldrive", url: url)
        }
        return items.sorted { lhs, rhs in
            if lhs.url.path == "/" || rhs.url.path == "/" {
                return lhs.url.path == "/" && rhs.url.path != "/"
            }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }
}
