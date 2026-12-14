// Copyright (c) Files Community
// Licensed under the MIT License.

import CoreServices
import FilesStorage
import Foundation

// ponytail: NaturalLanguageSearch, tag queries and omnibar result suggestions are not ported; add them with the search suggestions UI.
@MainActor
final class FolderSearch {
    var query: String?
    var folder: String?
    var maxItemCount = 0 // 0: no limit

    /// Raised on a throttle with the results found since the previous tick.
    var searchTick: (([ListedItem]) -> Void)?

    private var usedMaxItemCount: Int { maxItemCount > 0 ? maxItemCount : .max }
    private var results: [ListedItem] = []
    private var pendingResults: [ListedItem] = []
    private var lastTick: ContinuousClock.Instant?

    func searchAsync() async -> [ListedItem] {
        guard let query, !query.isEmpty, let folder else { return [] }
        let root = URL(fileURLWithPath: URL(fileURLWithPath: folder).realPath, isDirectory: true)
        // macOS: Windows Search indexed state -> whether Spotlight has an entry for the folder itself.
        // ponytail: an indexed folder is searched through Spotlight only, so hidden items and excluded
        // subfolders (which Spotlight skips) are missed; add upstream's hidden-only walk if that matters.
        // macOS: upstream's "$" prefix passes raw AQS to Windows Search -> raw Spotlight query syntax.
        if query.hasPrefix("$") ? true : await Self.isIndexed(root) {
            guard let predicate = NSPredicate(fromMetadataQueryString: Self.spotlightQueryString(for: query)) else { return [] }
            await searchSpotlight(predicate, in: root)
        } else {
            await searchByWalking(root, matching: query)
        }
        return results
    }

    // ponytail: AQS property operators (kind:, date:, size:) search as plain text; map them to kMDItem attributes when asked.
    nonisolated static func spotlightQueryString(for query: String) -> String {
        if query.hasPrefix("$") { return String(query.dropFirst()) }
        let name = "kMDItemFSName == \"*\(escaped(query))*\"cd"
        let words = query.split(whereSeparator: \.isWhitespace).map { "kMDItemTextContent == \"\(escaped(String($0)))*\"cdw" }
        return words.isEmpty ? name : "\(name) || (\(words.joined(separator: " && ")))"
    }

    // "*" stays a wildcard, as in upstream's AQS and Win32 name expressions.
    private nonisolated static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    @concurrent
    nonisolated static func isIndexed(_ folder: URL) async -> Bool {
        let parent = folder.deletingLastPathComponent()
        guard parent.path != folder.path else { return true }
        let string = "kMDItemFSName == \"\(escaped(folder.lastPathComponent).replacingOccurrences(of: "*", with: "\\*"))\""
        guard let query = MDQueryCreate(nil, string as CFString, nil, nil) else { return false }
        MDQuerySetSearchScope(query, [parent.path] as CFArray, 0)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return false }
        return (0..<MDQueryGetResultCount(query)).contains { index in
            let item = unsafeBitCast(MDQueryGetResultAtIndex(query, index), to: MDItem.self)
            return MDItemCopyAttribute(item, kMDItemPath) as? String == folder.path
        }
    }

    private func searchSpotlight(_ predicate: NSPredicate, in root: URL) async {
        let spotlight = NSMetadataQuery()
        spotlight.operationQueue = .main
        spotlight.searchScopes = [root]
        spotlight.predicate = predicate
        guard spotlight.start() else { return }
        defer { spotlight.stop() }
        var seen: Set<String> = [root.path]
        var gathering = true
        var next = 0
        // ponytail: polls the gathering state; results are only shown on a 500 ms tick anyway.
        while gathering, results.count < usedMaxItemCount {
            try? await Task.sleep(for: .milliseconds(100))
            if Task.isCancelled { return }
            gathering = spotlight.isGathering
            spotlight.disableUpdates()
            // New results arrive at the end while gathering; the last pass reads them all in case Spotlight reordered.
            let range = gathering ? next..<spotlight.resultCount : 0..<spotlight.resultCount
            next = spotlight.resultCount
            let paths = range.compactMap {
                (spotlight.result(at: $0) as? NSMetadataItem)?.value(forAttribute: kMDItemPath as String) as? String
            }.filter { seen.insert($0).inserted }
            spotlight.enableUpdates()
            for path in paths { await addResult(URL(fileURLWithPath: path)) }
        }
    }

    private func searchByWalking(_ root: URL, matching query: String) async {
        let preferences = Ioc.default.getService(IFoldersSettingsService.self)
        let showHidden = preferences?.showHiddenItems ?? true
        let showDotFiles = preferences?.showDotFiles ?? true
        let matches = AsyncStream<URL> { continuation in
            let walk = Task.detached {
                // macOS: FindFirstFileEx over every directory -> FileManager enumeration that does not descend
                // into packages or symlinks, and skips hidden folders when hidden items are not shown.
                let names = NSPredicate(format: "SELF LIKE[cd] %@", "*\(query)*")
                let enumerator = FileManager.default.enumerator(
                    at: root, includingPropertiesForKeys: nil,
                    options: showHidden ? [.skipsPackageDescendants] : [.skipsPackageDescendants, .skipsHiddenFiles]
                )
                while let url = enumerator?.nextObject() as? URL, !Task.isCancelled {
                    let name = url.lastPathComponent
                    if !showDotFiles, name.hasPrefix(".") {
                        enumerator?.skipDescendants()
                        continue
                    }
                    if names.evaluate(with: name) { continuation.yield(url) }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in walk.cancel() }
        }
        for await url in matches {
            await addResult(url)
            if results.count >= usedMaxItemCount { return }
        }
    }

    private func addResult(_ url: URL) async {
        guard !Task.isCancelled, results.count < usedMaxItemCount,
              let storable = try? await MacOSStorable.tryParse(url) else { return }
        let preferences = Ioc.default.getService(IFoldersSettingsService.self)
        guard (preferences?.showHiddenItems ?? true) || !storable.attributes.isHidden,
              (preferences?.showDotFiles ?? true) || !storable.name.hasPrefix(".") else { return }
        let item: ListedItem
        if let folder = storable as? MacOSFolder {
            item = MacOSStorageEnumerator.getFolder(folder)
        } else if let file = storable as? MacOSFile {
            item = MacOSStorageEnumerator.getFile(file)
        } else {
            return
        }
        await UniversalStorageEnumerator.loadFileTagsAsync([item])
        results.append(item)
        pendingResults.append(item)
        let now = ContinuousClock.now
        if lastTick.map({ now - $0 >= .milliseconds(500) }) ?? true {
            lastTick = now
            searchTick?(pendingResults)
            pendingResults = []
        }
    }
}
