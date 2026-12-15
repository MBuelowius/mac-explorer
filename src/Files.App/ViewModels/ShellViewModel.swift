// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesStorage
import FilesShared
import Foundation
import QuickLookThumbnailing
import UniformTypeIdentifiers

@MainActor
final class ShellViewModel {
    struct Location: Codable, Equatable {
        var path: String
        var type: ContentPageTypes
        var query: String? = nil
        var settingsItem: String? = nil
        var archive: ZipStorageFolder? = nil

        static let home = Self(path: "Home", type: .home)
    }

    let propertyChanged = PassthroughSubject<String, Never>()
    let contentChanged = PassthroughSubject<Void, Never>()
    private(set) var history: NavigationHistory<Location>
    private(set) var folder: ListedItem?
    private(set) var listedItems: [ListedItem] = []
    private(set) var selectedItems: [ListedItem] = []
    private(set) var groups: [GroupedCollection<ListedItem>] = []
    private(set) var loadTask: Task<Void, Never>?
    private(set) var isLoading = false
    private(set) var adaptiveLayout: LayoutTypes = .details
    private(set) var loadError: Error?
    private var entries: [ListedItem] = []
    private var selection: Set<String> = []
    private var watcher: MacOSFolderChangeWatcher?
    private var watcherChanges: AnyCancellable?
    private var settingsChanges: AnyCancellable?
    private var refreshPending = false
    private var syncStatusTask: Task<Void, Never>?
    private var gitPropertiesTask: Task<Void, Never>?
    private var gitSettingsChanges: AnyCancellable?
    private(set) var gitDirectory: String?
    private(set) var isValidGitDirectory = false
    private static var ftpCredentials: [String: FTPAddress.Credentials] = [:]
    private let thumbnails = NSCache<NSString, NSImage>()

    var location: Location { history.current }
    var workingDirectory: String? { location.type != .zipFolder && location.path.hasPrefix("/") ? location.path : nil }
    var canRefresh: Bool { workingDirectory != nil || [.ftp, .zipFolder].contains(location.type) || location.path.hasPrefix("tag:") }
    var canNavigateBackward: Bool { !history.backStack.isEmpty }
    var canNavigateForward: Bool { !history.forwardStack.isEmpty }
    var canNavigateToParent: Bool {
        if location.type == .ftp { return FTPAddress(location.path)?.parent != nil }
        return workingDirectory != nil || [.searchResults, .recycleBin, .zipFolder].contains(location.type)
    }
    var sortOption: SortOption = .name { didSet { applyFilesAndFoldersChanges() } }
    var sortDirection: SortDirection = .ascending { didSet { applyFilesAndFoldersChanges() } }
    var groupOption: GroupOption = .none { didSet { applyFilesAndFoldersChanges() } }
    var groupDirection: SortDirection = .ascending { didSet { applyFilesAndFoldersChanges() } }
    var groupByDateUnit: GroupByDateUnit = .month { didSet { applyFilesAndFoldersChanges() } }
    var sortDirectoriesAlongsideFiles = false { didSet { applyFilesAndFoldersChanges() } }
    var sortFilesFirst = false { didSet { applyFilesAndFoldersChanges() } }
    var filesAndFoldersFilter = "" { didSet { applyFilesAndFoldersChanges() } }

    init(history: NavigationHistory<Location>) {
        self.history = history
        thumbnails.countLimit = 256
        let layout = Ioc.default.getRequiredService(ILayoutSettingsService.self)
        sortOption = layout.defaultSortOption
        sortDirection = layout.defaultDirectorySortDirection
        groupOption = layout.defaultGroupOption
        groupDirection = layout.defaultDirectoryGroupDirection
        groupByDateUnit = layout.defaultGroupByDateUnit
        sortDirectoriesAlongsideFiles = layout.defaultSortDirectoriesAlongsideFiles
        sortFilesFirst = layout.defaultSortFilesFirst
        settingsChanges = Ioc.default.getRequiredService(IFoldersSettingsService.self).propertyChanged.sink { [weak self] key in
            if ["ShowHiddenItems", "ShowDotFiles", "CalculateFolderSizes", "ShowThumbnails"].contains(key) {
                self?.refreshItems()
            } else if ["ShowFileExtensions", "SizeUnitFormat"].contains(key) {
                self?.applyFilesAndFoldersChanges()
            }
        }
        gitSettingsChanges = layout.propertyChanged
            .filter { $0.hasPrefix("ShowGit") || $0 == "FolderViewPreferences" || $0 == "SyncFolderPreferencesAcrossDirectories" }
            .compactMap { [weak self] _ in self?.visibleGitMetadata }
            .removeDuplicates(by: ==)
            .sink { [weak self] _ in self?.loadGitPropertiesAsync() }
        locationChanged()
    }

    isolated deinit {
        loadTask?.cancel()
        gitPropertiesTask?.cancel()
        syncStatusTask?.cancel()
    }

    static func location(for input: String?, relativeTo directory: String? = nil) -> Location? {
        guard let input, !input.isEmpty, input != "Home", input != "Home".getLocalizedResource() else { return .home }
        switch input {
        case "ReleaseNotes": return .init(path: input, type: .releaseNotes)
        case "Settings": return .init(path: input, type: .settings)
        case "Network": return .init(path: input, type: .folder)
        default: break
        }
        if FTPAddress.matches(input) { return FTPAddress(input).map { .init(path: $0.path, type: .ftp) } }
        if input.hasPrefix("tag:") { return .init(path: input, type: .folder) }
        guard let url = URL.navigationURL(input, relativeTo: directory) else { return nil }
        if let archive = ZipStorageFolder(path: url.path) { return .init(path: url.path, type: .zipFolder, archive: archive) }
        let trash = Ioc.default.getRequiredService(IStorageTrashBinService.self)
        // macOS: upstream's IsPageTypeCloudDrive comes from the folder's sync status; an iCloud folder is a cloud drive page.
        let type: ContentPageTypes = trash.isUnderTrashBin(url.path) ? .recycleBin
            : CloudDriveSyncStatus(path: url.path).isCloud ? .cloudDrive : .folder
        return .init(path: url.path, type: type)
    }

    func navigate(to next: Location) {
        guard location != next else { return }
        history.navigate(to: next)
        locationChanged()
    }

    func navigateToFTP(_ address: FTPAddress) {
        if let credentials = address.credentials { Self.ftpCredentials[address.endpoint] = credentials }
        let next = Location(path: address.path, type: .ftp)
        if location == next { refreshItems() }
        else { navigate(to: next) }
    }

    func retryFTP(with credentials: FTPAddress.Credentials) {
        guard location.type == .ftp, let address = FTPAddress(location.path) else { return }
        Self.ftpCredentials[address.endpoint] = credentials
        refreshItems()
    }

    func backClick() {
        guard canNavigateBackward else { return }
        history.goBack()
        locationChanged()
    }

    func forwardClick() {
        guard canNavigateForward else { return }
        history.goForward()
        locationChanged()
    }

    func upClick() {
        guard canNavigateToParent else { return }
        if location.type == .ftp, let parent = FTPAddress(location.path)?.parent {
            navigate(to: .init(path: parent.path, type: .ftp))
        } else if location.type == .searchResults, let path = workingDirectory, let destination = Self.location(for: path) {
            navigate(to: destination)
        } else if location.type != .recycleBin, location.path.hasPrefix("/"),
                  let parent = URL(fileURLWithPath: location.path).navigationParent,
                  let destination = Self.location(for: parent.path) {
            navigate(to: destination)
        } else {
            navigate(to: .home)
        }
    }

    func removeLastPageFromBackStack() {
        history.removeLastPageFromBackStack()
        propertyChanged.send("canNavigateBackward")
    }

    private func locationChanged() {
        loadTask?.cancel()
        watcherChanges = nil
        watcher?.stopWatcher()
        watcher = nil
        refreshPending = false
        folder = nil
        entries = []
        adaptiveLayout = .details
        selection = []
        filesAndFoldersFilter = ""
        // macOS: open() on Desktop, Documents or Downloads waits for the privacy prompt, so the watcher starts once the
        // listing, which runs off the main actor, has been allowed. ponytail: changes made during the load are missed.
        watchSyncStatus()
        refreshItems()
        propertyChanged.send("pageType")
        contentChanged.send()
    }

    private func startWatcher() {
        if watcher == nil, location.type != .searchResults, let path = workingDirectory {
            let watcher = MacOSFolderChangeWatcher(url: URL(fileURLWithPath: path, isDirectory: true))
            do {
                try watcher.startWatcher()
                watcherChanges = watcher.folderChanged.sink { [weak self] _ in
                    guard let self else { return }
                    if isLoading { refreshPending = true } else { refreshItems() }
                }
                self.watcher = watcher
            } catch {
                FileLoggerProvider().createLogger("Storage").warning("Could not watch the current directory")
            }
        }
    }

    // ponytail: polls iCloud status every 2 s while an iCloud folder is open, because the directory watcher does not
    // see downloads or uploads finish. A pass costs about 0.07 ms per item off the main actor; a per-item
    // NSFilePresenter is the upgrade if very large folders make this too slow.
    private func watchSyncStatus() {
        syncStatusTask?.cancel()
        guard location.type == .cloudDrive else { return }
        syncStatusTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard let self else { return }
                guard !isLoading else { continue }
                let items = entries
                var changed = false
                for case let (item, status?) in zip(items, await Self.syncStatuses(items.map(\.itemPath)))
                    where status != item.syncStatusUI.syncStatus {
                    item.syncStatusUI.syncStatus = status
                    changed = true
                }
                if changed { applyFilesAndFoldersChanges() }
            }
        }
    }

    @concurrent
    private nonisolated static func syncStatuses(_ paths: [String?]) async -> [CloudDriveSyncStatus?] {
        paths.map { $0.map(CloudDriveSyncStatus.init(path:)) }
    }

    func refreshIfNoWatcherExistsAsync() async {
        if watcher == nil, !isLoading, location.type != .ftp { refreshItems() }
        await loadTask?.value
    }

    func refreshItems() {
        loadTask?.cancel()
        let location = location
        loadError = nil
        isLoading = canRefresh || location.path == "Network"
        propertyChanged.send("isLoading")
        guard isLoading else {
            loadTask = nil
            return
        }
        loadTask = Task { [weak self] in
            do {
                let folder: (any BaseStorageFolder)?
                let entries: [ListedItem]
                var gitDirectory: String?
                var isValidGitDirectory = false
                if location.type == .ftp, let address = FTPAddress(location.path) {
                    folder = nil
                    let listing = try await FTPDirectory.entries(at: address, credentials: Self.ftpCredentials[address.endpoint])
                    try Task.checkCancellation()
                    let settings = Ioc.default.getRequiredService(IFoldersSettingsService.self)
                    entries = listing.compactMap { entry in
                        let hidden = entry.address.name.hasPrefix(".")
                        guard !hidden || (settings.showHiddenItems && settings.showDotFiles) else { return nil }
                        let item = ListedItem()
                        item.itemPath = entry.address.path
                        item.itemNameRaw = entry.address.name
                        item.primaryItemAttribute = entry.isFolder ? .folder : .file
                        item.itemType = (entry.isFolder ? "Folder" : "File").getLocalizedResource()
                        item.isHiddenItem = hidden
                        item.opacity = hidden ? 0.4 : 1
                        item.fileExtension = entry.isFolder ? nil : (entry.address.name as NSString).pathExtension
                        item.itemDateModifiedReal = entry.modified
                        if !entry.isFolder, let size = entry.size {
                            item.isSizeKnown = true
                            item.fileSizeBytes = size
                        }
                        return item
                    }
                } else if location.path.hasPrefix("tag:") {
                    folder = nil
                    let tags = Ioc.default.getRequiredService(IFileTagsService.self)
                    let matches = try await tags.getItemsForTagAsync(String(location.path.dropFirst(4)))
                    var tagged: [ListedItem] = []
                    for item in matches {
                        try Task.checkCancellation()
                        if let folder = try? await SystemStorageFolder.fromPathAsync(item.storable.id) {
                            tagged.append(UniversalStorageEnumerator.addFolderAsync(folder))
                        } else if let file = try? await SystemStorageFile.fromPathAsync(item.storable.id) {
                            tagged.append(UniversalStorageEnumerator.addFileAsync(file))
                        }
                    }
                    await UniversalStorageEnumerator.loadFileTagsAsync(tagged)
                    entries = tagged
                } else if location.type == .zipFolder {
                    guard let archive = location.archive else { throw CocoaError(.fileNoSuchFile) }
                    folder = nil
                    let showDotFiles = Ioc.default.getRequiredService(IFoldersSettingsService.self).showDotFiles
                    entries = try await archive.list().filter { showDotFiles || !$0.name.hasPrefix(".") }.map { entry in
                        let item = ListedItem(folderRelativeId: entry.path)
                        item.archiveEntry = (archive.child(entry.name), entry)
                        item.itemPath = (location.path as NSString).appendingPathComponent(entry.name)
                        item.itemNameRaw = entry.name
                        item.itemDateModifiedReal = entry.modified
                        item.primaryItemAttribute = entry.isDirectory || entry.isZip ? .folder : .file
                        if !entry.isDirectory {
                            item.fileExtension = (entry.name as NSString).pathExtension
                            item.fileSizeBytes = entry.size
                            item.isSizeKnown = true
                        }
                        let type = entry.isDirectory ? UTType.folder : UTType(filenameExtension: item.fileExtension ?? "") ?? .data
                        item.itemType = type.localizedDescription
                        return item
                    }
                } else if location.type == .searchResults, location.path.hasPrefix("/") {
                    folder = try await SystemStorageFolder.fromPathAsync(URL(fileURLWithPath: location.path).realPath)
                    self?.entries = []
                    self?.applyFilesAndFoldersChanges()
                    let search = FolderSearch()
                    search.query = location.query
                    search.folder = location.path
                    search.searchTick = { [weak self] items in
                        guard let self, !Task.isCancelled else { return }
                        // Appended unsorted, as upstream's AppendSearchResultsAsync does; the final apply sorts once.
                        self.entries += items
                        self.listedItems += self.filtered(items)
                        self.propertyChanged.send("listedItems")
                    }
                    entries = await search.searchAsync()
                } else if location.path.hasPrefix("/") {
                    let directory = try await SystemStorageFolder.fromPathAsync(URL(fileURLWithPath: location.path).realPath)
                    folder = directory
                    // Upstream treats a repository without a HEAD commit as no repository.
                    let git = Ioc.default.getService(IVersionControlService.self)
                    gitDirectory = git?.getGitRepositoryPath(directory.path, root: "/")
                    if let git, let gitDirectory { isValidGitDirectory = await git.getRepositoryHeadName(gitDirectory) != nil }
                    entries = try await UniversalStorageEnumerator.listEntries(directory, isGitRepo: isValidGitDirectory)
                } else {
                    throw CocoaError(.fileNoSuchFile)
                }
                try Task.checkCancellation()
                guard let self else { return }
                self.folder = folder.map { UniversalStorageEnumerator.addFolderAsync($0) }
                self.propertyChanged.send("folder")
                self.entries = entries
                if self.gitDirectory != gitDirectory || self.isValidGitDirectory != isValidGitDirectory {
                    self.gitDirectory = gitDirectory
                    self.isValidGitDirectory = isValidGitDirectory
                    self.propertyChanged.send("gitDirectory")
                }
                self.startWatcher()
                self.applyFilesAndFoldersChanges()
                self.loadGitPropertiesAsync()
                let layout = AdaptiveLayoutHelpers.layout(for: entries)
                if self.adaptiveLayout != layout {
                    self.adaptiveLayout = layout
                    self.propertyChanged.send("adaptiveLayout")
                }
                self.finishLoading()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.loadError = error
                self.folder = nil
                self.watcher?.stopWatcher()
                self.watcher = nil
                self.watcherChanges = nil
                self.entries = []
                self.applyFilesAndFoldersChanges()
                self.finishLoading()
            }
        }
    }

    // Upstream loads git properties per realized item for the visible columns; here one pass covers the folder.
    private var visibleGitMetadata: (status: Bool, commit: Bool) {
        let layout = Ioc.default.getRequiredService(ILayoutSettingsService.self)
        let columns = FolderViewSettings(settings: layout, path: workingDirectory).columns.visibility
        let commitColumns = [DetailsLayoutColumnIds.gitLastCommitDate, DetailsLayoutColumnIds.gitLastCommitMessage,
                             DetailsLayoutColumnIds.gitCommitAuthor, DetailsLayoutColumnIds.gitLastCommitSha]
        return (columns[DetailsLayoutColumnIds.gitStatus] == true, commitColumns.contains { columns[$0] == true })
    }

    func loadGitPropertiesAsync() {
        gitPropertiesTask?.cancel()
        let (getStatus, getCommit) = visibleGitMetadata
        let items = entries.compactMap { $0 as? GitItem }.filter {
            (getStatus && !$0.statusPropertiesInitialized) || (getCommit && !$0.commitPropertiesInitialized)
        }
        guard isValidGitDirectory, let gitDirectory, !items.isEmpty,
              let git = Ioc.default.getService(IVersionControlService.self) else { return }
        gitPropertiesTask = Task { [weak self] in
            let models = await git.getGitInformationForItems(gitDirectory, items.compactMap(\.itemPath),
                                                             getStatus: getStatus, getCommit: getCommit)
            guard !Task.isCancelled, let self else { return }
            for item in items {
                if let path = item.itemPath, let model = models[path] { Self.applyGitProperties(item, model, getStatus, getCommit) }
            }
            applyFilesAndFoldersChanges()
        }
    }

    private static func applyGitProperties(_ gitItem: GitItem, _ gitItemModel: GitItemModel, _ getStatus: Bool, _ getCommit: Bool) {
        if getStatus {
            gitItem.statusPropertiesInitialized = true
            gitItem.unmergedGitStatusName = gitItemModel.statusHumanized
        }
        if getCommit {
            gitItem.commitPropertiesInitialized = true
            gitItem.gitLastCommitDate = gitItemModel.lastCommitDate
            gitItem.gitLastCommitMessage = gitItemModel.lastCommitMessage
            gitItem.gitLastCommitAuthor = gitItemModel.lastCommitAuthor
            gitItem.gitLastCommitSha = gitItemModel.lastCommitSha.map { String($0.prefix(7)) }
            gitItem.gitLastCommitFullSha = gitItemModel.lastCommitSha
        }
    }

    private func finishLoading() {
        isLoading = false
        propertyChanged.send("isLoading")
        if refreshPending {
            refreshPending = false
            refreshItems()
        }
    }

    private func applyFilesAndFoldersChanges() {
        listedItems = SortingHelper.orderFileList(
            filtered(entries), sortOption, sortDirection, sortDirectoriesAlongsideFiles: sortDirectoriesAlongsideFiles,
            sortFilesFirst: sortFilesFirst
        )
        if let key = GroupingHelper.getItemGroupKeySelector(groupOption, groupByDateUnit) {
            let info = GroupingHelper.getGroupInfoSelector(groupOption, groupByDateUnit)
            groups = Dictionary(grouping: listedItems) { key($0) ?? "" }.map { name, items in
                let group = GroupedCollection(key: name, items: items)
                info.initial?(group)
                group.getExtendedGroupHeaderInfo = info.extended
                return group
            }.sorted { left, right in
                let leftIndex = left.model.sortIndexOverride
                let rightIndex = right.model.sortIndexOverride
                if leftIndex != rightIndex {
                    return groupDirection == .ascending ? leftIndex < rightIndex : leftIndex > rightIndex
                }
                let order = left.model.text.localizedStandardCompare(right.model.text)
                return groupDirection == .ascending ? order == .orderedAscending : order == .orderedDescending
            }
        } else {
            groups = []
        }
        setSelection(selection)
        propertyChanged.send("listedItems")
    }

    private func filtered(_ items: [ListedItem]) -> [ListedItem] {
        filesAndFoldersFilter.isEmpty ? items : items.filter {
            $0.itemNameRaw?.localizedStandardContains(filesAndFoldersFilter) == true
        }
    }

    func setSelection(_ paths: Set<String>) {
        let next = listedItems.filter { $0.itemPath.map(paths.contains) == true }
        guard !selectedItems.elementsEqual(next, by: { $0 === $1 }) else { return }
        selectedItems = next
        selection = Set(selectedItems.compactMap(\.itemPath))
        propertyChanged.send("selectedItems")
    }

    // macOS: Windows Shell icon and thumbnail extraction -> NSWorkspace and Quick Look representations.
    func icon(for item: ListedItem) -> NSImage {
        if let image = item.customIcon ?? item.fileImage { return image }
        if location.type == .ftp {
            let type = item.fileExtension.flatMap { UTType(filenameExtension: $0) }
            return NSWorkspace.shared.icon(for: item.isFolder ? .folder : type ?? .item)
        }
        if let entry = item.archiveEntry?.entry {
            let type = entry.isDirectory ? UTType.folder : UTType(filenameExtension: item.fileExtension ?? "") ?? .data
            let image = NSWorkspace.shared.icon(for: type)
            item.fileImage = image
            return image
        }
        if let path = item.itemPath {
            let image = NSWorkspace.shared.icon(forFile: path)
            item.fileImage = image
            return image
        }
        return NSWorkspace.shared.icon(for: item.isFolder ? UTType.folder : UTType.item)
    }

    func thumbnail(for item: ListedItem, size: CGFloat, scale: CGFloat) async -> NSImage? {
        guard let path = item.itemPath, !Task.isCancelled else { return nil }
        let key = "\(size):\(scale):\(item.fileSizeBytes):\(item.itemDateModifiedReal?.timeIntervalSince1970 ?? 0):\(path)" as NSString
        if let cached = thumbnails.object(forKey: key) { return cached }
        let request = QLThumbnailGenerator.Request(
            fileAt: URL(fileURLWithPath: path), size: NSSize(width: size, height: size),
            scale: scale, representationTypes: [.lowQualityThumbnail, .thumbnail]
        )
        // macOS: Finder-style framing (page border and shadow on documents) instead of a bare preview.
        request.iconMode = true
        let generator = QLThumbnailGenerator.shared
        let result = try? await withTaskCancellationHandler {
            try await generator.generateBestRepresentation(for: request)
        } onCancel: {
            generator.cancel(request)
        }
        guard let result, !Task.isCancelled else { return nil }
        let image = NSImage(cgImage: result.cgImage, size: .zero)
        thumbnails.setObject(image, forKey: key)
        return image
    }
}
