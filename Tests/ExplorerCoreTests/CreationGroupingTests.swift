import Foundation
import Testing
@testable import ExplorerCore

private func creationGroupingEntry(_ url: URL, created: Date, modified: Date) throws -> FileEntry {
    try FileManager.default.setAttributes([.creationDate: created, .modificationDate: modified], ofItemAtPath: url.path)
    let entry = try FileEntry(url: url)
    // Whole-second fixture dates avoid comparing a rounded birth time with a fractional Date().
    try #require(entry.created == created)
    try #require(entry.modified == modified)
    return entry
}

@Test(arguments: FileGroupDirection.allCases)
func creationGroupingUsesTheModifiedCalendarBoundariesAndChronologicalDirection(_ direction: FileGroupDirection) throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "America/Los_Angeles"))
    calendar.firstWeekday = 2
    let today = try #require(calendar.date(from: DateComponents(year: 2024, month: 3, day: 11)))
    let yesterday = try #require(calendar.date(byAdding: .day, value: -1, to: today))
    let week = try #require(calendar.date(byAdding: .day, value: -7, to: today))
    let month = try #require(calendar.date(byAdding: .month, value: -1, to: today))
    #expect(today.timeIntervalSince(yesterday) == 23 * 3600)
    let dates = [today.addingTimeInterval(43200), today, today.addingTimeInterval(-60), yesterday,
                 yesterday.addingTimeInterval(-60), week, week.addingTimeInterval(-60), month,
                 month.addingTimeInterval(-60), today.addingTimeInterval(2 * 86400)]
    let modified = Date(timeIntervalSince1970: 1_900_000_000)
    let entries = try dates.enumerated().map { index, date in
        try creationGroupingEntry(fixture.file("date\(index).txt"), created: date, modified: modified)
    }
    let groups = FileGrouping.dateCreated.sections(in: entries, direction: direction, now: today.addingTimeInterval(43200), calendar: calendar)
    let titles = ["Last month", "Earlier this month", "Last week", "Yesterday", "Today", "Future"]
    let indexes = [[7, 8], [6], [4, 5], [2, 3], [0, 1], [9]]
    #expect(groups.map(\.title) == (direction == .ascending ? titles : Array(titles.reversed())))
    #expect(groups.map(\.indexes) == (direction == .ascending ? indexes : Array(indexes.reversed())))
    #expect(groups.flatMap(\.indexes).sorted() == Array(entries.indices))
    #expect(FileGrouping.dateModified.sections(in: entries, now: today, calendar: calendar).map(\.indexes) == [Array(entries.indices)])
    let modifiedEntries = try dates.enumerated().map { index, date in
        try creationGroupingEntry(fixture.file("modified\(index).txt"), created: month.addingTimeInterval(-86400), modified: date)
    }
    #expect(FileGrouping.dateModified.sections(in: modifiedEntries, direction: direction, now: today, calendar: calendar) == groups)
    #expect(FileGrouping.dateCreated.sections(in: entries, now: today, calendar: calendar)
        == FileGrouping.dateCreated.sections(in: entries, direction: .ascending, now: today, calendar: calendar))
}

@Test(arguments: [SortField.name, .modified], [true, false])
func creationGroupDirectionKeepsIndependentItemSortingAndFolderOrder(_ sort: SortField, _ itemAscending: Bool) throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(secondsFromGMT: 0))
    let today = try #require(calendar.date(from: DateComponents(year: 2024, month: 10, day: 28)))
    let old = try #require(calendar.date(byAdding: .year, value: -1, to: today))
    let modified = Date(timeIntervalSince1970: 1_900_000_000)
    let urls = try [fixture.file("beta10.txt"), fixture.folder("Folder"), fixture.file("beta2.txt"), fixture.file("today.txt")]
    let entries = try urls.enumerated().map { index, url in
        try creationGroupingEntry(url, created: index == 3 ? today : old, modified: modified.addingTimeInterval(Double(index) * 86400))
    }
    var options = BrowseOptions()
    options.sort = sort
    options.ascending = itemAscending
    let arranged = options.arrange(entries)
    let oldFiles = (sort == .name) == itemAscending ? ["beta2.txt", "beta10.txt"] : ["beta10.txt", "beta2.txt"]
    for direction in FileGroupDirection.allCases {
        let groups = FileGrouping.dateCreated.sections(in: arranged, direction: direction, now: today, calendar: calendar)
        #expect(groups.map(\.title) == (direction == .ascending ? ["Last year", "Today"] : ["Today", "Last year"]))
        let older = try #require(groups.first { $0.title == "Last year" })
        #expect(older.indexes.map { arranged[$0].name } == ["Folder"] + oldFiles)
        #expect(older.indexes == older.indexes.sorted())
        #expect(groups.first { $0.title == "Today" }?.indexes.map { arranged[$0].name } == ["today.txt"])
        #expect(groups.flatMap(\.indexes).sorted() == Array(arranged.indices))
        #expect(options.arrange(entries) == arranged)
        #expect(options.sort == sort)
        #expect(options.ascending == itemAscending)
    }
}

@Test func creationGroupingAddsAStableRawValueWithoutChangingExistingChoices() throws {
    #expect(FileGrouping.allCases.map(\.rawValue) == ["none", "kind", "dateModified", "name", "size", "dateCreated", "tags", "folderPath"])
    for grouping in FileGrouping.allCases {
        #expect(try JSONDecoder().decode(FileGrouping.self, from: JSONEncoder().encode(grouping)) == grouping)
    }
    #expect(FileGrouping(rawValue: "unknown") == nil)
    let saved = SavedTab(path: "/primary", options: BrowseOptions(), icons: true, companionPath: "/secondary", iconGrouping: "dateCreated", companionIconGrouping: "dateModified", groupDirection: "ascending", companionGroupDirection: "descending")
    let restored = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(saved))
    #expect(restored.iconGrouping == "dateCreated")
    #expect(restored.companionIconGrouping == "dateModified")
    #expect(restored.groupDirection == "ascending")
    #expect(restored.companionGroupDirection == "descending")
}
