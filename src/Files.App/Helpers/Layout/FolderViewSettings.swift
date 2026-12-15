// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Foundation

// View edits keep inheriting mode and sort defaults until the folder has its own layout preferences.
struct FolderViewPreferences: Codable, Equatable {
    var columns = FolderColumnPreferences()
    var zoom: [String: Int] = [:]
}

struct FolderColumnPreferences: Codable, Equatable {
    var order: [String]?
    var visibility: [String: Bool] = [:]
    var widths: [String: Double] = [:]
}

@MainActor
struct FolderViewSettings {
    private let settings: any ILayoutSettingsService
    private let path: String?

    init(settings: any ILayoutSettingsService, path: String?) {
        self.settings = settings
        self.path = path.map { URL(fileURLWithPath: $0).standardizedFileURL.realPath }
    }

    var columns: FolderColumnPreferences {
        (overrides?.columns ?? FolderColumnPreferences()).resolvingDefaults(in: settings)
    }

    var detailsPresentation: DetailsPresentation {
        DetailsPresentation(columns: columns, zoom: size(.details), autoSize: settings.autoSizeColumnsInDetailsLayout)
    }

    private var overrides: FolderViewPreferences? {
        guard let path, !settings.syncFolderPreferencesAcrossDirectories else { return nil }
        return settings.folderViewPreferences[path]
    }

    func setColumns(_ changes: FolderColumnPreferences) {
        guard changes != FolderColumnPreferences() else { return }
        if updateFolder({ preferences in
            if let order = changes.order { preferences.columns.order = order }
            preferences.columns.visibility.merge(changes.visibility) { _, value in value }
            preferences.columns.widths.merge(changes.widths) { _, value in value }
        }) { return }
        changes.apply(to: settings)
    }

    func size(_ zoom: LayoutZoom) -> Int {
        if let size = overrides?.zoom[zoom.rawValue], zoom.sizes.contains(size) { return size }
        return zoom.defaultSize(in: settings)
    }

    func setSize(_ size: Int, for zoom: LayoutZoom) {
        guard zoom.sizes.contains(size), size != self.size(zoom) else { return }
        if updateFolder({ $0.zoom[zoom.rawValue] = size }) { return }
        zoom.setDefaultSize(size, in: settings)
    }

    func changes<Value: Equatable>(
        matching isRelevantSetting: @escaping (String) -> Bool,
        read: @escaping (Self) -> Value
    ) -> AnyPublisher<Value, Never> {
        settings.propertyChanged
            .filter { $0 == "FolderViewPreferences" || $0 == "SyncFolderPreferencesAcrossDirectories" || isRelevantSetting($0) }
            .map { _ in read(self) }
            .prepend(read(self))
            .removeDuplicates()
            .dropFirst()
            .eraseToAnyPublisher()
    }

    private func updateFolder(_ change: (inout FolderViewPreferences) -> Void) -> Bool {
        guard let path, !settings.syncFolderPreferencesAcrossDirectories else { return false }
        var entries = settings.folderViewPreferences
        let previous = entries[path] ?? FolderViewPreferences()
        var updated = previous
        change(&updated)
        if updated != previous {
            entries[path] = updated
            settings.folderViewPreferences = entries
        }
        return true
    }
}

enum LayoutZoom: String, CaseIterable {
    case details = "DetailsViewSize"
    case list = "ListViewSize"
    case cards = "CardsViewSize"
    case grid = "GridViewSize"
    case columns = "ColumnsViewSize"

    init?(layout: LayoutTypes) {
        switch layout {
        case .details: self = .details
        case .list: self = .list
        case .cards: self = .cards
        case .grid: self = .grid
        case .columns: self = .columns
        case .none, .adaptive: return nil
        }
    }

    var layout: LayoutTypes {
        switch self {
        case .details: .details
        case .list: .list
        case .cards: .cards
        case .grid: .grid
        case .columns: .columns
        }
    }

    var sizes: ClosedRange<Int> {
        switch self {
        case .details: DetailsViewSizeKind.compact.rawValue...DetailsViewSizeKind.extraLarge.rawValue
        case .list: ListViewSizeKind.compact.rawValue...ListViewSizeKind.extraLarge.rawValue
        case .cards: CardsViewSizeKind.small.rawValue...CardsViewSizeKind.extraLarge.rawValue
        case .grid: GridViewSizeKind.small.rawValue...GridViewSizeKind.extraLarge.rawValue
        case .columns: ColumnsViewSizeKind.compact.rawValue...ColumnsViewSizeKind.extraLarge.rawValue
        }
    }

    @MainActor fileprivate func defaultSize(in settings: any ILayoutSettingsService) -> Int {
        switch self {
        case .details: settings.detailsViewSize.rawValue
        case .list: settings.listViewSize.rawValue
        case .cards: settings.cardsViewSize.rawValue
        case .grid: settings.gridViewSize.rawValue
        case .columns: settings.columnsViewSize.rawValue
        }
    }

    @MainActor fileprivate func setDefaultSize(_ size: Int, in settings: any ILayoutSettingsService) {
        switch self {
        case .details: settings.detailsViewSize = DetailsViewSizeKind(rawValue: size)!
        case .list: settings.listViewSize = ListViewSizeKind(rawValue: size)!
        case .cards: settings.cardsViewSize = CardsViewSizeKind(rawValue: size)!
        case .grid: settings.gridViewSize = GridViewSizeKind(rawValue: size)!
        case .columns: settings.columnsViewSize = ColumnsViewSizeKind(rawValue: size)!
        }
    }
}


struct DetailsPresentation: Equatable {
    let columns: FolderColumnPreferences
    let zoom: Int
    let autoSize: Bool

    static func usesSetting(_ key: String) -> Bool {
        key == "DetailsViewSize" || key == "ColumnOrder" || key == "AutoSizeColumnsInDetailsLayout" ||
            key.hasPrefix("Show") || key.hasSuffix("ColumnWidth")
    }
}
@MainActor
extension FolderColumnPreferences {
    private typealias IDs = DetailsLayoutColumnIds

    private static let settingsKeys: [String: (
        visibility: ReferenceWritableKeyPath<any ILayoutSettingsService, Bool>?,
        width: ReferenceWritableKeyPath<any ILayoutSettingsService, Double>
    )] = [
        IDs.name: (nil, \ILayoutSettingsService.nameColumnWidth),
        IDs.tag: (\ILayoutSettingsService.showFileTagColumn, \ILayoutSettingsService.tagColumnWidth),
        IDs.path: (\ILayoutSettingsService.showPathColumn, \ILayoutSettingsService.pathColumnWidth),
        IDs.originalPath: (\ILayoutSettingsService.showOriginalPathColumn, \ILayoutSettingsService.originalPathColumnWidth),
        IDs.dateDeleted: (\ILayoutSettingsService.showDateDeletedColumn, \ILayoutSettingsService.dateDeletedColumnWidth),
        IDs.dateModified: (\ILayoutSettingsService.showDateColumn, \ILayoutSettingsService.dateModifiedColumnWidth),
        IDs.dateCreated: (\ILayoutSettingsService.showDateCreatedColumn, \ILayoutSettingsService.dateCreatedColumnWidth),
        IDs.itemType: (\ILayoutSettingsService.showTypeColumn, \ILayoutSettingsService.typeColumnWidth),
        IDs.size: (\ILayoutSettingsService.showSizeColumn, \ILayoutSettingsService.sizeColumnWidth),
        IDs.status: (\ILayoutSettingsService.showSyncStatusColumn, \ILayoutSettingsService.syncStatusColumnWidth),
        IDs.gitStatus: (\ILayoutSettingsService.showGitStatusColumn, \ILayoutSettingsService.gitStatusColumnWidth),
        IDs.gitLastCommitDate: (\ILayoutSettingsService.showGitLastCommitDateColumn, \ILayoutSettingsService.gitLastCommitDateColumnWidth),
        IDs.gitLastCommitMessage: (\ILayoutSettingsService.showGitLastCommitMessageColumn, \ILayoutSettingsService.gitLastCommitMessageColumnWidth),
        IDs.gitCommitAuthor: (\ILayoutSettingsService.showGitCommitAuthorColumn, \ILayoutSettingsService.gitCommitAuthorColumnWidth),
        IDs.gitLastCommitSha: (\ILayoutSettingsService.showGitLastCommitShaColumn, \ILayoutSettingsService.gitLastCommitShaColumnWidth)
    ]

    func resolvingDefaults(in settings: any ILayoutSettingsService) -> Self {
        var result = self
        result.order = order ?? settings.columnOrder
        for (id, keys) in Self.settingsKeys {
            if result.visibility[id] == nil, let key = keys.visibility { result.visibility[id] = settings[keyPath: key] }
            if result.widths[id] == nil { result.widths[id] = settings[keyPath: keys.width] }
        }
        return result
    }

    fileprivate func apply(to settings: any ILayoutSettingsService) {
        for (id, value) in visibility {
            if let key = Self.settingsKeys[id]?.visibility { settings[keyPath: key] = value }
        }
        for (id, value) in widths {
            if let key = Self.settingsKeys[id]?.width { settings[keyPath: key] = value }
        }
        if let order { settings.columnOrder = order }
    }

    func isVisible(_ definition: DetailsLayoutColumnDefinition) -> Bool {
        DetailsLayoutColumnOrder.isRequired(definition.id) || (visibility[definition.id] ?? definition.isVisibleByDefault)
    }

    func reordering(_ visible: [String]) -> [String] {
        let prior = DetailsLayoutColumnOrder(savedOrder: order ?? [], propertyColumnIds: []).ids
        let shown = Set(visible)
        var reordered = visible.makeIterator()
        // Keep the slots of hidden columns so they return to their previous positions.
        return prior.map { shown.contains($0) ? reordered.next() ?? $0 : $0 }
    }
}
