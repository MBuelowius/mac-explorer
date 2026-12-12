// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesShared
import Observation

@MainActor
@Observable
class LocationItem: ExpandableSidebarItemBase, INavigationControlItem {
    var icon: NSImage?
    var iconData: Data?
    var text: String
    var path: String?
    var itemType: NavigationControlItemType { .location }
    var isDefaultLocation = false
    var selectsOnInvoked = true
    var isHidden = false
    var isInvalid = false
    var section: SectionType
    var menuOptions: ContextMenuOptions?
    var isHeader = false
    var toolTip: String?
    override var expansionPath: String? { path }
    var isPinned: Bool {
        guard let path else { return false }
        return Ioc.default.getService(IQuickAccessService.self)?.isItemPinned(path) == true
    }

    var children: BulkConcurrentObservableCollection<any INavigationControlItem>? {
        isExpandableFolder || !childItems.items.isEmpty ? childItems : nil
    }

    // macOS: WinUI ImageIconSource -> an AppKit image.
    var iconElement: NSImage? { icon }

    init(text: String = "", path: String? = nil, section: SectionType = .home) {
        self.text = text
        self.path = path
        self.section = section
        super.init()
        isExpandableFolder = path?.hasPrefix("/") == true
    }

    static func createSubfolder(_ entry: SubfolderEntry, sharedIcon: NSImage? = nil) -> LocationItem {
        let item = LocationItem(text: entry.name, path: entry.path)
        item.isHidden = entry.isHidden
        item.hasUnrealizedChildren = entry.hasSubfolders
        item.icon = sharedIcon
        item.menuOptions = ContextMenuOptions(isLocationItem: true, showProperties: true)
        return item
    }
}

@MainActor
@Observable
final class RecycleBinLocationItem: LocationItem {
    private(set) var spaceUsed: Int64?
    private let trash: any IStorageTrashBinService
    @ObservationIgnored private var subscription: AnyCancellable?
    @ObservationIgnored private var refresh: Task<Void, Never>?

    init(trash: any IStorageTrashBinService = Ioc.default.getRequiredService(IStorageTrashBinService.self)) {
        self.trash = trash
        // macOS: the Recycle Bin shell location -> the home-volume Trash directory.
        let title = "MacOS.Trash".getLocalizedResource()
        super.init(text: title, path: trash.trashURL.path, section: .pinned)
        isExpandableFolder = false
        isDefaultLocation = true
        icon = NSImage(systemSymbolName: "trash", accessibilityDescription: title)
        menuOptions = ContextMenuOptions(isLocationItem: true, showEmptyRecycleBin: true)
        subscription = trash.stateChanged.sink { [weak self] in self?.refreshSpaceUsed() }
        do { try trash.startWatching() }
        catch { FileLoggerProvider().createLogger("Trash").warning("Could not watch the home Trash") }
        refreshSpaceUsed()
    }

    private func refreshSpaceUsed() {
        refresh?.cancel()
        refresh = Task { [weak self, trash] in
            let size = try? await trash.getSizeAsync()
            guard !Task.isCancelled, let self else { return }
            spaceUsed = size
            toolTip = size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
        }
    }
}
