import Foundation
import Testing
@testable import ExplorerCore

@Test(arguments: FileGroupDirection.allCases)
func directionLeavesEmptyAndUngroupedEntriesUnchanged(_ direction: FileGroupDirection) throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let entries = try ["zebra.txt", "apple.txt"].map { try FileEntry(url: fixture.file($0)) }
    for grouping in FileGrouping.allCases {
        #expect(grouping.sections(in: [], direction: direction).isEmpty)
    }
    let groups = FileGrouping.none.sections(in: entries, direction: direction)
    #expect(groups.map(\.title) == [""])
    #expect(groups.map(\.indexes) == [[0, 1]])
}

@Test(arguments: [true, false])
func groupDirectionReordersNameAndKindSectionsIndependentlyOfItemSort(_ itemAscending: Bool) throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let urls = try [fixture.file("apple10.txt"), fixture.file("zebra.png"), fixture.folder("appleFolder"), fixture.file("apple2.txt"), fixture.file("Beta.txt")]
    let entries = try urls.map { try FileEntry(url: $0) }
    var options = BrowseOptions()
    options.ascending = itemAscending
    let arranged = options.arrange(entries)
    let ascending = FileGrouping.name.sections(in: arranged, direction: .ascending)
    let descending = FileGrouping.name.sections(in: arranged, direction: .descending)
    #expect(FileGrouping.name.sections(in: arranged) == ascending)
    #expect(ascending.map(\.title) == ["A", "B", "Z"])
    #expect(descending.map(\.title) == ["Z", "B", "A"])
    let apples = try #require(descending.first { $0.title == "A" })
    #expect(apples.indexes.map { arranged[$0].name } == (itemAscending
        ? ["appleFolder", "apple2.txt", "apple10.txt"]
        : ["appleFolder", "apple10.txt", "apple2.txt"]))
    let kinds = Set(arranged.map(\.kind)).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    #expect(kinds.count > 1)
    let kindAscending = FileGrouping.kind.sections(in: arranged)
    let kindDescending = FileGrouping.kind.sections(in: arranged, direction: .descending)
    #expect(kindAscending.map(\.title) == kinds)
    #expect(kindDescending.map(\.title) == Array(kinds.reversed()))
    for grouping in [FileGrouping.name, .kind] {
        let up = grouping.sections(in: arranged, direction: .ascending)
        let down = grouping.sections(in: arranged, direction: .descending)
        #expect(down.flatMap(\.indexes).sorted() == Array(arranged.indices))
        for section in down {
            #expect(section.indexes == up.first { $0.title == section.title }?.indexes)
        }
    }
    #expect(options.ascending == itemAscending)
    #expect(options.arrange(entries) == arranged)
}

@Test func descendingSizeRanksKeepFoldersFirstAndEverySectionInEntryOrder() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let folder = try fixture.folder("Folder")
    let package = try fixture.folder("Package.app")
    let sizes: [UInt64] = [0, 16_001, 1_000_001, 128_000_001, 1_000_000_001, 5_000_000_001]
    let files = try sizes.enumerated().map { index, size in
        let url = try fixture.file("size\(index).bin", contents: "")
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        // Sparse files exercise real metadata without allocating gigabytes of fixture data.
        try handle.truncate(atOffset: size)
        return url
    }
    let entries = try ([files[2], folder, files[5], files[0], package, files[4], files[1], files[3]]).map { try FileEntry(url: $0) }
    let ascending = FileGrouping.size.sections(in: entries)
    #expect(ascending.map(\.title) == ["Not calculated", "0 B - 16 KiB", "16 KiB - 1 MiB", "1 MiB - 128 MiB", "128 MiB - 1 GiB", "1 GiB - 5 GiB", "5 GiB +"])
    let descending = FileGrouping.size.sections(in: entries, direction: .descending)
    #expect(descending.map(\.title) == ["Not calculated", "5 GiB +", "1 GiB - 5 GiB", "128 MiB - 1 GiB", "1 MiB - 128 MiB", "16 KiB - 1 MiB", "0 B - 16 KiB"])
    #expect(descending.map(\.indexes) == [[1, 4], [2], [5], [7], [0], [6], [3]])
    let foldersOnly = try [package, folder].map { try FileEntry(url: $0) }
    #expect(FileGrouping.size.sections(in: foldersOnly, direction: .descending).map(\.indexes) == [[0, 1]])
    let filesOnly = try files.map { try FileEntry(url: $0) }
    #expect(FileGrouping.size.sections(in: filesOnly, direction: .descending).map(\.indexes) == [[5], [4], [3], [2], [1], [0]])
}

@Test func descendingRelativeDateRanksKeepItemsWithinEachBucketUnchanged() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let today = calendar.date(from: DateComponents(year: 2026, month: 10, day: 28))!
    let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
    let week = calendar.date(byAdding: .day, value: -7, to: today)!
    let month = calendar.date(byAdding: .month, value: -1, to: today)!
    let dates = [today, month.addingTimeInterval(-1), week, yesterday, month, today.addingTimeInterval(3600)]
    let entries = try dates.enumerated().map { index, date in
        let url = try fixture.file("date\(index).txt")
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        return try FileEntry(url: url)
    }
    let descending = FileGrouping.dateModified.sections(in: entries, direction: .descending, now: today, calendar: calendar)
    #expect(descending.map(\.title) == ["Today", "Yesterday", "Previous 7 Days", "Previous Month", "Older"])
    #expect(descending.map(\.indexes) == [[0, 5], [3], [2], [4], [1]])
    let ascending = FileGrouping.dateModified.sections(in: entries, direction: .ascending, now: today, calendar: calendar)
    #expect(ascending.map(\.title) == ["Older", "Previous Month", "Previous 7 Days", "Yesterday", "Today"])
    #expect(ascending.map(\.indexes) == [[1], [4], [2], [3], [0, 5]])
    #expect(FileGrouping.dateModified.sections(in: entries, now: today, calendar: calendar) == ascending)
}

@Test func directionSessionFieldsAreOptionalAndIndependentOfSortOptions() throws {
    var options = BrowseOptions()
    options.ascending = false
    let legacy = SavedTab(path: "/primary", options: options, icons: true, companionPath: "/secondary", iconGrouping: "name", companionOptions: BrowseOptions(), companionIconGrouping: "size")
    let data = try JSONEncoder().encode(legacy)
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["groupDirection"] == nil)
    #expect(object["companionGroupDirection"] == nil)
    var restored = try JSONDecoder().decode(SavedTab.self, from: data)
    #expect(restored.groupDirection == nil)
    #expect(restored.companionGroupDirection == nil)
    restored.groupDirection = "ascending"
    restored.companionGroupDirection = "descending"
    let decoded = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(restored))
    #expect(decoded.groupDirection == "ascending")
    #expect(decoded.companionGroupDirection == "descending")
    #expect(decoded.options == options)
    #expect(decoded.companionOptions == BrowseOptions())
    #expect(decoded.iconGrouping == "name")
    #expect(decoded.companionIconGrouping == "size")
    #expect(decoded.path == legacy.path)
    #expect(decoded.companionPath == legacy.companionPath)
}
