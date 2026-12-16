// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls
import FilesShared
import Observation

@MainActor
final class SidebarViewModel {
    final class SidebarItem: ISidebarItemPresentationModel {
        let location: any INavigationControlItem
        let themedIcon: String
        var sectionItems: [SidebarItem]?
        var subfolders: [SidebarItem] = []
        var didChangeExpansion: ((Bool) -> Void)?
        var childChanges: AnyCancellable?

        init(_ location: any INavigationControlItem, themedIcon: String) {
            self.location = location
            self.themedIcon = themedIcon
        }

        var text: String { location.text }
        var path: String? { location.path }
        var toolTip: String? { location.toolTip ?? path }
        var children: [any ISidebarItemModel]? { sectionItems ?? (isLeafWithChildren ? subfolders : nil) }
        var isExpanded: Bool {
            get { location.isExpanded }
            set {
                guard newValue != location.isExpanded else { return }
                location.isExpanded = newValue
                didChangeExpansion?(newValue)
            }
        }
        var isLeafWithChildren: Bool { (location as? ExpandableSidebarItemBase)?.isLeafWithChildren == true }
        var hasUnrealizedChildren: Bool {
            guard let folder = location as? ExpandableSidebarItemBase else { return false }
            return folder.isExpandableFolder && (!folder.isLoaded || folder.hasUnrealizedChildren)
        }
        var canReorder: Bool { location.section == .pinned && location.path != nil && (location as? LocationItem)?.isDefaultLocation != true }
        var iconElement: NSView? {
            // Section headers keep upstream's coloured section images.
            if sectionItems != nil,
               let image = SidebarSectionIcons.image(for: location.section, appearance: NSApp.effectiveAppearance) {
                return NSImageView(image: image)
            }
            // macOS: a tag row shows its colour as a dot, as Finder does, instead of upstream's tinted tag glyph.
            if let tag = (location as? FileTagItem)?.fileTag {
                let symbol = FileTagsHelper.finderLabel(forColor: tag.color) == 0 ? "circle" : "circle.fill"
                let dot = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 10, weight: .regular).applying(.init(paletteColors: [tag.displayColor])))
                return NSImageView(image: dot ?? NSImage())
            }
            // macOS: upstream's Fluent glyphs and shell icons -> template SF Symbols, which the source list tints
            // with the accent colour like Finder's sidebar.
            return NSImageView(image: NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) ?? NSImage())
        }

        private var symbolName: String {
            switch themedIcon {
            case "Home": "house"
            case "RecycleBin": "trash"
            case "Drive": (location as? DriveItem)?.isRemovable == true ? "externaldrive" : "internaldrive"
            case "CloudDrive": path?.hasSuffix("com~apple~CloudDocs") == true ? "icloud" : "cloud"
            case "NetworkDrive": "network"
            case "Tag": "tag"
            default: path.flatMap { Self.knownFolderSymbols[$0] } ?? "folder"
            }
        }

        // Matched by path, not display name: localized folder names ("Dokumente") differ from the English ones.
        private static let knownFolderSymbols: [String: String] = {
            let folders: [(FileManager.SearchPathDirectory, String)] = [
                (.desktopDirectory, "desktopcomputer"), (.documentDirectory, "doc"),
                (.downloadsDirectory, "arrow.down.circle"), (.musicDirectory, "music.note"),
                (.picturesDirectory, "photo"), (.moviesDirectory, "film")
            ]
            var symbols = [FileManager.default.homeDirectoryForCurrentUser.path: "house"]
            for (directory, symbol) in folders {
                for url in FileManager.default.urls(for: directory, in: .userDomainMask) { symbols[url.path] = symbol }
            }
            return symbols
        }()
        var contentOpacity: CGFloat { (location as? LocationItem)?.isHidden == true ? 0.4 : 1 }
    }

    private let quickAccess = Ioc.default.getRequiredService(IQuickAccessService.self)
    private let drives = Ioc.default.getRequiredService(DrivesViewModel.self)
    private let network = Ioc.default.getRequiredService(INetworkService.self)
    private let tags = Ioc.default.getRequiredService(IFileTagsSettingsService.self)
    private let general = Ioc.default.getRequiredService(IGeneralSettingsService.self)
    private var observations: Set<AnyCancellable> = []
    private var modelsBySection: [SectionType: [String: SidebarItem]] = [:]
    private var sections: [SectionType: SidebarItem] = [:]
    private(set) var flatSidebarItems: [SidebarItem] = []
    let changed = PassthroughSubject<Void, Never>()

    init() {
        quickAccess.pinnedFoldersChanged.sink { [weak self] _ in self?.reload() }.store(in: &observations)
        tags.onTagsUpdated.sink { [weak self] in self?.reload() }.store(in: &observations)
        general.propertyChanged.sink { [weak self] key in
            if ["ShowPinnedSection", "ShowDrivesSection", "ShowCloudDrivesSection", "ShowNetworkSection", "ShowFileTagsSection"].contains(key) {
                self?.reload()
            }
        }.store(in: &observations)
        observeVolumes()
        reload()
        Task { [drives, network] in
            do {
                try await drives.updateDrivesAsync()
                try await network.updateMountedVolumesAsync()
            }
            catch { FileLoggerProvider().createLogger("Sidebar").warning("Could not load mounted drives") }
        }
    }

    private func observeVolumes() {
        withObservationTracking {
            _ = drives.drives
            _ = network.mountedVolumes
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.observeVolumes()
                self?.reload()
            }
        }
    }

    private func makeItem(_ location: any INavigationControlItem, icon: String) -> SidebarItem {
        let item = SidebarItem(location, themedIcon: icon)
        if let folder = location as? ExpandableSidebarItemBase {
            item.childChanges = folder.childItems.collectionChanged.sink { [weak self, weak item, weak folder] in
                guard let self, let item, let folder else { return }
                let previous = Dictionary(item.subfolders.compactMap { model in model.path.map { ($0, model) } },
                                          uniquingKeysWith: { first, _ in first })
                item.subfolders = folder.childItems.items.map { child in
                    child.path.flatMap { previous[$0] } ?? makeItem(child, icon: "Folder")
                }
                changed.send()
            }
        }
        return item
    }

    private func reload() {
        var nextModels: [SectionType: [String: SidebarItem]] = [:]
        func item(_ location: any INavigationControlItem, icon: String) -> SidebarItem {
            guard let path = location.path else { return makeItem(location, icon: icon) }
            let model: SidebarItem
            if let existing = modelsBySection[location.section]?[path], existing.location === location || (location is LocationItem && existing.text == location.text) {
                model = existing
            } else {
                model = makeItem(location, icon: icon)
            }
            nextModels[location.section, default: [:]][path] = model
            return model
        }

        func section(_ type: SectionType, title: String, icon: String, children: [SidebarItem], expansion: ReferenceWritableKeyPath<any IGeneralSettingsService, Bool>) -> SidebarItem {
            let model = sections[type] ?? makeItem(LocationItem(text: title.getLocalizedResource(), section: type), icon: icon)
            model.location.isExpanded = general[keyPath: expansion]
            model.sectionItems = children
            model.didChangeExpansion = { [weak self] expanded in self?.general[keyPath: expansion] = expanded }
            sections[type] = model
            return model
        }

        var rows = [item(LocationItem(text: "Home".getLocalizedResource(), path: "Home"), icon: "Home")]
        if general.showPinnedSection {
            let pinned = quickAccess.pinnedFolders.map { path in
                let location = LocationItem(text: FileManager.default.displayName(atPath: path), path: path, section: .pinned)
                location.isExpandableFolder = false
                location.menuOptions = ContextMenuOptions(isLocationItem: true, showUnpinItem: true, showProperties: true)
                return item(location, icon: "Folder")
            }
            let trash = Ioc.default.getRequiredService(RecycleBinLocationItem.self)
            rows.append(section(.pinned, title: "Pinned", icon: "Pin", children: pinned + [item(trash, icon: "RecycleBin")], expansion: \.isPinnedSectionExpanded))
        }

        if general.showDrivesSection {
            let local = drives.drives.filter { !$0.isNetwork }.map { item($0, icon: "Drive") }
            rows.append(section(.drives, title: "Drives", icon: "Drive", children: local, expansion: \.isDriveSectionExpanded))
        }

        // macOS: Windows cloud-provider registration -> File Provider domains under ~/Library/CloudStorage and iCloud Drive.
        if general.showCloudDrivesSection {
            let home = FileManager.default.homeDirectoryForCurrentUser
            let providers = (try? FileManager.default.contentsOfDirectory(
                at: home.appending(path: "Library/CloudStorage"), includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )) ?? []
            let iCloud = home.appending(path: "Library/Mobile Documents/com~apple~CloudDocs")
            let cloud = (providers + [iCloud]).filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            let locations = cloud.map { url in
                item(LocationItem(text: FileManager.default.displayName(atPath: url.path), path: url.path, section: .cloudDrives), icon: "CloudDrive")
            }
            rows.append(section(.cloudDrives, title: "SidebarCloudDrives", icon: "CloudDrive", children: locations, expansion: \.isCloudDriveSectionExpanded))
        }

        // macOS: Windows network discovery -> mounted network shares.
        if general.showNetworkSection {
            let shares = network.mountedVolumes.map { item($0, icon: "NetworkDrive") }
            rows.append(section(.network, title: "Network", icon: "Network", children: shares, expansion: \.isNetworkSectionExpanded))
        }
        if general.showFileTagsSection {
            let items = tags.fileTagList.compactMap { tag -> SidebarItem? in
                guard let id = tag.uid, let name = tag.name else { return nil }
                let model = FileTagItem(text: name, path: "tag:\(id)")
                model.fileTag = tag
                return item(model, icon: "Tag")
            }
            rows.append(section(.fileTag, title: "FileTags", icon: "Tag", children: items, expansion: \.isFileTagsSectionExpanded))
        }
        modelsBySection = nextModels
        flatSidebarItems = rows
        changed.send()
    }

    func canReorderPinnedItem(_ args: ItemDragOverEventArgs) -> Bool {
        guard args.dropTarget.canReorder, args.dropPosition != .center,
              let source = args.droppedItem.string(forType: SidebarView.reorderPasteboardType),
              let destination = args.dropTarget.path, source != destination else { return false }
        return quickAccess.isItemPinned(source) && quickAccess.isItemPinned(destination)
    }

    func reorderPinnedItem(_ args: ItemDroppedEventArgs) -> Bool {
        guard canReorderPinnedItem(args),
              let source = args.droppedItem.string(forType: SidebarView.reorderPasteboardType),
              let destination = args.dropTarget.path else { return false }
        let after = args.dropPosition == .bottom
        Task { [quickAccess] in
            var paths = quickAccess.pinnedFolders
            guard let sourceIndex = paths.firstIndex(of: source) else { return }
            paths.remove(at: sourceIndex)
            guard let destinationIndex = paths.firstIndex(of: destination) else { return }
            paths.insert(source, at: destinationIndex + (after ? 1 : 0))
            do { try await quickAccess.saveAsync(paths) }
            catch { FileLoggerProvider().createLogger("Sidebar").warning("Could not save pinned folder order") }
        }
        return true
    }

    func selection(for path: String?) -> SidebarItem? {
        guard let path else { return nil }
        func find(_ rows: [SidebarItem]) -> SidebarItem? {
            for row in rows {
                if row.path == path { return row }
                if let child = find(row.sectionItems ?? row.subfolders) { return child }
            }
            return nil
        }
        return find(flatSidebarItems)
    }
}
