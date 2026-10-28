import Foundation

public struct FileGroup: Equatable, Sendable {
    public let title: String
    public let indexes: [Int]
}

public enum FileGroupDirection: String, CaseIterable, Codable, Sendable {
    case ascending, descending
}

public enum FileGrouping: String, CaseIterable, Codable, Sendable {
    case none, kind, dateModified, name, size, dateCreated

    public var isDate: Bool { self == .dateModified || self == .dateCreated }

    public func sections(in entries: [FileEntry], direction: FileGroupDirection = .ascending, dateUnit: FileGroupDateUnit = .year, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> [FileGroup] {
        guard !entries.isEmpty else { return [] }
        guard self != .none else { return [FileGroup(title: "", indexes: Array(entries.indices))] }
        // Missing units adopt faithful Year grouping; the former five rolling buckets are retired.
        let dateGrouping = isDate ? CalendarDateGrouping(now: now, calendar: calendar, locale: locale) : nil
        var dateRanks: [String: Int] = [:]
        var groups: [String: [Int]] = [:]
        for (index, entry) in entries.enumerated() {
            let title: String
            switch self {
            case .none: title = ""
            case .kind: title = entry.kind
            case .name:
                // Keep the first grapheme intact rather than splitting upstream's UTF-16 code unit.
                title = String(entry.name.prefix(1)).uppercased(with: Locale(identifier: "en_US_POSIX"))
            case .size:
                // A directory's filesystem entry size does not describe its contents.
                title = entry.isDirectory ? "Not calculated" : Self.sizeTitle(bytes: entry.size)
            case .dateModified, .dateCreated:
                let date = self == .dateCreated ? entry.created : entry.modified
                let label = dateGrouping!.label(for: date, unit: dateUnit)
                title = label.title
                dateRanks[title] = label.rank
            }
            groups[title, default: []].append(index)
        }
        let titles: [String]
        switch self {
        case .dateModified, .dateCreated:
            titles = groups.keys.sorted {
                let left = dateRanks[$0]!, right = dateRanks[$1]!
                return left == right ? $0 < $1 : left < right
            }
        case .size:
            // ShellViewModel.OrderGroups keeps folders before file ranges in either direction.
            let ranges = direction == .ascending ? Self.sizeTitles : Array(Self.sizeTitles.reversed())
            titles = (["Not calculated"] + ranges).filter { groups[$0] != nil }
        case .name:
            titles = groups.keys.sorted {
                let comparison = $0.localizedStandardCompare($1)
                return comparison == .orderedSame ? $0 < $1 : comparison == .orderedAscending
            }
        default: titles = groups.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        let orderedTitles = direction == .ascending || self == .size ? titles : Array(titles.reversed())
        return orderedTitles.map { FileGroup(title: $0, indexes: groups[$0]!) }
    }

    // Files 37506839, GroupingHelper.cs:132-169 uses strict comparisons and these range labels.
    private static let sizeTitles = ["0 B - 16 KiB", "16 KiB - 1 MiB", "1 MiB - 128 MiB", "128 MiB - 1 GiB", "1 GiB - 5 GiB", "5 GiB +"]

    public static func sizeTitle(bytes: Int64) -> String {
        let thresholds: [Int64] = [16_000, 1_000_000, 128_000_000, 1_000_000_000, 5_000_000_000]
        return sizeTitles[thresholds.prefix { bytes > $0 }.count]
    }
}
