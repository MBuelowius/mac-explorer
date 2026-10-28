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

    public func sections(in entries: [FileEntry], direction: FileGroupDirection = .ascending, now: Date = Date(), calendar: Calendar = .current) -> [FileGroup] {
        guard !entries.isEmpty else { return [] }
        guard self != .none else { return [FileGroup(title: "", indexes: Array(entries.indices))] }
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let week = calendar.date(byAdding: .day, value: -7, to: today)!
        let month = calendar.date(byAdding: .month, value: -1, to: today)!
        let dateTitles = ["Today", "Yesterday", "Previous 7 Days", "Previous Month", "Older"]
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
                if date >= today { title = dateTitles[0] }
                else if date >= yesterday { title = dateTitles[1] }
                else if date >= week { title = dateTitles[2] }
                else if date >= month { title = dateTitles[3] }
                else { title = dateTitles[4] }
            }
            groups[title, default: []].append(index)
        }
        let titles: [String]
        switch self {
        case .dateModified, .dateCreated:
            // Upstream date ranks grow toward Today; ascending starts with the oldest bucket.
            titles = dateTitles.reversed().filter { groups[$0] != nil }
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
