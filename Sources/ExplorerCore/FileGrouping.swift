import Foundation

public struct FileGroup: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let indexes: [Int]

    init(title: String, indexes: [Int], id: String? = nil, subtitle: String? = nil) {
        self.id = id ?? title
        self.title = title
        self.subtitle = subtitle
        self.indexes = indexes
    }
}

public enum FileGroupDirection: String, CaseIterable, Codable, Sendable {
    case ascending, descending
}

public enum FileGrouping: String, CaseIterable, Codable, Sendable {
    case none, kind, dateModified, name, size, dateCreated, tags, folderPath

    public var isDate: Bool { self == .dateModified || self == .dateCreated }

    public func sections(in entries: [FileEntry], direction: FileGroupDirection = .ascending, dateUnit: FileGroupDateUnit = .year, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> [FileGroup] {
        guard !entries.isEmpty else { return [] }
        guard self != .none else { return [FileGroup(title: "", indexes: Array(entries.indices))] }
        // Missing units adopt faithful Year grouping; the former five rolling buckets are retired.
        let dateGrouping = isDate ? CalendarDateGrouping(now: now, calendar: calendar, locale: locale) : nil
        var dateRanks: [String: Int] = [:]
        var groups: [String: [Int]] = [:]
        var titlesByKey: [String: String] = [:]
        var subtitlesByKey: [String: String] = [:]
        for (index, entry) in entries.enumerated() {
            let title: String
            // File standardization can consult symlinks and erase /private aliases; grouping is lexical.
            let parent = self == .folderPath ? entry.url.absoluteURL.standardized.deletingLastPathComponent() : nil
            switch self {
            case .none: title = ""
            case .kind: title = entry.kind
            case .name:
                // Keep the first grapheme intact rather than splitting upstream's UTF-16 code unit.
                title = String(entry.name.prefix(1)).uppercased(with: Locale(identifier: "en_US_POSIX"))
            case .size:
                // A directory's filesystem entry size does not describe its contents.
                title = entry.isDirectory ? "Not calculated" : Self.sizeTitle(bytes: entry.size)
            case .tags:
                // Files uses the first stored UID. Finder exposes ordered names, so equal names coalesce.
                title = entry.tags.first?.name ?? NSLocalizedString("Untagged", comment: "Group for items without Finder tags")
            case .folderPath:
                // Files gates this to Library/Search; native collections also allow single-folder groups.
                title = parent!.path == "/" ? "/" : parent!.lastPathComponent
            case .dateModified, .dateCreated:
                let date = self == .dateCreated ? entry.created : entry.modified
                let label = dateGrouping!.label(for: date, unit: dateUnit)
                title = label.title
                dateRanks[title] = label.rank
            }
            let key: String
            if let parent {
                key = "folderPath:\(parent.path)"
                subtitlesByKey[key] = parent.path
            } else if self == .kind {
                // Files 37506839 groups ordinary folders by ItemType and files by lowercased extension.
                // Keep native directory classification; Windows shortcuts are not POSIX symlinks.
                let ext = entry.url.pathExtension
                // Win32 leaves dotless names null; Path.GetExtension can also return an empty string.
                let extensionLabel = ext.isEmpty ? (entry.url.lastPathComponent.contains(".") ? "" : nil) : ".\(ext)"
                key = entry.isDirectory ? entry.kind : extensionLabel?.lowercased() ?? " "
                if groups[key] == nil, !entry.isDirectory {
                    subtitlesByKey[key] = extensionLabel
                }
            } else {
                // A real tag named Untagged must remain distinct from the localized no-tag header.
                key = self == .tags ? entry.tags.first.map { "tag:\($0.name)" } ?? "untagged" : title
            }
            if groups[key] == nil { titlesByKey[key] = title }
            groups[key, default: []].append(index)
        }
        let keys: [String]
        switch self {
        case .dateModified, .dateCreated:
            keys = groups.keys.sorted {
                let left = dateRanks[$0]!, right = dateRanks[$1]!
                return left == right ? $0 < $1 : left < right
            }
        case .size:
            // ShellViewModel.OrderGroups keeps folders before file ranges in either direction.
            let ranges = direction == .ascending ? Self.sizeTitles : Array(Self.sizeTitles.reversed())
            keys = (["Not calculated"] + ranges).filter { groups[$0] != nil }
        case .name:
            keys = groups.keys.sorted {
                let comparison = $0.localizedStandardCompare($1)
                return comparison == .orderedSame ? $0 < $1 : comparison == .orderedAscending
            }
        case .kind, .tags:
            keys = groups.keys.sorted {
                if self == .kind {
                    let leftDirectory = entries[groups[$0]![0]].isDirectory
                    let rightDirectory = entries[groups[$1]![0]].isDirectory
                    if leftDirectory != rightDirectory { return leftDirectory }
                }
                let left = titlesByKey[$0]!, right = titlesByKey[$1]!
                let comparison = left.localizedStandardCompare(right)
                if comparison == .orderedSame { return left == right ? $0 < $1 : left < right }
                return comparison == .orderedAscending
            }
        case .folderPath:
            keys = groups.keys.sorted {
                let comparison = titlesByKey[$0]!.localizedStandardCompare(titlesByKey[$1]!)
                if comparison != .orderedSame { return comparison == .orderedAscending }
                let pathComparison = subtitlesByKey[$0]!.localizedStandardCompare(subtitlesByKey[$1]!)
                return pathComparison == .orderedSame ? $0.compare($1, options: .literal) == .orderedAscending : pathComparison == .orderedAscending
            }
        default: keys = groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        let orderedKeys = direction == .ascending || self == .size ? keys : Array(keys.reversed())
        return orderedKeys.map { FileGroup(title: titlesByKey[$0]!, indexes: groups[$0]!, id: $0, subtitle: subtitlesByKey[$0]) }
    }

    // Files 37506839, GroupingHelper.cs:132-169 uses strict comparisons and these range labels.
    private static let sizeTitles = ["0 B - 16 KiB", "16 KiB - 1 MiB", "1 MiB - 128 MiB", "128 MiB - 1 GiB", "1 GiB - 5 GiB", "5 GiB +"]

    public static func sizeTitle(bytes: Int64) -> String {
        let thresholds: [Int64] = [16_000, 1_000_000, 128_000_000, 1_000_000_000, 5_000_000_000]
        return sizeTitles[thresholds.prefix { bytes > $0 }.count]
    }
}
