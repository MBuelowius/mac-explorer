// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import CoreServices
import FilesShared
import Foundation

@MainActor
final class WindowsRecentItemsService: IWindowsRecentItemsService {
    private static let itemLimit = 20
    private static let lookbackDays = 30
    private static let removedKey = "HomeRecentItemsRemoved"
    private static let clearedKey = "HomeRecentItemsClearedAt"
    private let query = NSMetadataQuery()
    private let defaults: UserDefaults
    private let trash: any IStorageTrashBinService
    private var subscriptions: Set<AnyCancellable> = []
    private var removed: [String: Date]
    private var clearedAt: Date
    private var hasGathered = false
    private var queryCutoff: Date?

    let recentFilesChanged = PassthroughSubject<Void, Never>()
    private(set) var recentFiles: [RecentItem] = []

    init(settings: any IGeneralSettingsService, trash: any IStorageTrashBinService, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.trash = trash
        removed = defaults.dictionary(forKey: Self.removedKey) as? [String: Date] ?? [:]
        clearedAt = defaults.object(forKey: Self.clearedKey) as? Date ?? .distantPast

        query.operationQueue = .main
        for name in [Notification.Name.NSMetadataQueryDidFinishGathering, .NSMetadataQueryDidUpdate] {
            NotificationCenter.default.publisher(for: name, object: query).sink { [weak self] _ in
                self?.hasGathered = true
                self?.updateResults()
            }.store(in: &subscriptions)
        }
        settings.propertyChanged.filter { $0 == "ShowRecentFilesWidget" }.sink { [weak self, weak settings] _ in
            guard let self, settings?.showRecentFilesWidget == false else { return }
            query.stop()
            queryCutoff = nil
            hasGathered = false
            recentFiles.removeAll()
        }.store(in: &subscriptions)
    }

    func updateRecentFiles() {
        let calendar = Calendar.current
        let windowStart = calendar.startOfDay(for: cutoff)
        if queryCutoff == windowStart {
            updateResults()
            return
        }

        // macOS: File Explorer Recent Items -> Spotlight-indexed files under home used in the last 30 days, up to 20 results.
        query.stop()
        hasGathered = false
        queryCutoff = windowStart
        query.searchScopes = [FileManager.default.homeDirectoryForCurrentUser]
        query.predicate = NSPredicate(format: "%K >= %@ AND NOT (%K == %@)",
                                      kMDItemLastUsedDate as String, windowStart as NSDate,
                                      kMDItemContentTypeTree as String, "public.folder")
        query.sortDescriptors = [
            NSSortDescriptor(key: kMDItemLastUsedDate as String, ascending: false),
            NSSortDescriptor(key: kMDItemPath as String, ascending: true)
        ]
        if !query.start() {
            queryCutoff = nil
            recentFiles.removeAll()
            recentFilesChanged.send()
            FileLoggerProvider().createLogger("RecentFiles").warning("Could not start the Spotlight query")
        }
    }

    // macOS: SHAddToRecentDocs removal and clearing -> exclusions from this widget, until a file is used again.
    func remove(_ item: RecentItem) {
        removed[item.url.path] = item.lastUsed
        defaults.set(removed, forKey: Self.removedKey)
        updateResults()
    }

    func clear() {
        clearedAt = Date()
        removed.removeAll()
        defaults.set(clearedAt, forKey: Self.clearedKey)
        defaults.removeObject(forKey: Self.removedKey)
        updateResults()
    }

    private var cutoff: Date {
        Calendar.current.date(byAdding: .day, value: -Self.lookbackDays, to: Date()) ?? .distantPast
    }

    private func updateResults() {
        guard hasGathered else { return }
        let earliest = cutoff
        let retained = removed.filter { $0.value >= earliest && $0.value > clearedAt }
        if retained.count != removed.count {
            removed = retained
            defaults.set(removed, forKey: Self.removedKey)
        }

        query.disableUpdates()
        var items: [RecentItem] = []
        var paths = Set<String>()
        for index in 0..<query.resultCount {
            guard let result = query.result(at: index) as? NSMetadataItem,
                  let date = result.value(forAttribute: kMDItemLastUsedDate as String) as? Date,
                  date >= earliest, date > clearedAt,
                  let path = result.value(forAttribute: kMDItemPath as String) as? String,
                  date > (removed[path] ?? .distantPast),
                  !trash.isUnderTrashBin(path), paths.insert(path).inserted else { continue }
            let url = URL(fileURLWithPath: path)
            // Attribute lookups leave file contents to the application that opens them.
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            items.append(RecentItem(url: url, name: url.lastPathComponent, lastUsed: date))
            if items.count == Self.itemLimit { break }
        }
        query.enableUpdates()
        if items.map(\.url) != recentFiles.map(\.url) || items.map(\.lastUsed) != recentFiles.map(\.lastUsed)
            || items.map(\.name) != recentFiles.map(\.name) {
            recentFiles = items
            recentFilesChanged.send()
        }
    }
}
