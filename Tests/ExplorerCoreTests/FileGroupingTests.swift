import Foundation
import Testing
@testable import ExplorerCore

@Test(arguments: FileGrouping.allCases)
func emptyGroupingHasNoSections(_ grouping: FileGrouping) {
    #expect(grouping.sections(in: []).isEmpty)
}

@Test func nameGroupingUsesUppercaseInitialGraphemesInsteadOfAlphabetRanges() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let names = ["apple.txt", "Apricot.txt", "zebra.txt", "1.txt", "9.txt", "_draft.txt", "éclair.txt", "e\u{301}tude.txt", "東京.txt", "δelta.txt", "istanbul.txt", "İzmir.txt", "\u{10428}name.txt", "किran.txt"]
    let entries = try names.map { try FileEntry(url: fixture.file($0)) }
    let groups = FileGrouping.name.sections(in: entries)
    let contents = Dictionary(uniqueKeysWithValues: groups.map { ($0.title, $0.indexes.map { entries[$0].name }) })
    #expect(contents["A"] == ["apple.txt", "Apricot.txt"])
    #expect(contents["Z"] == ["zebra.txt"])
    #expect(contents["1"] == ["1.txt"])
    #expect(contents["9"] == ["9.txt"])
    #expect(contents["_"] == ["_draft.txt"])
    #expect(contents["É"] == ["éclair.txt", "e\u{301}tude.txt"])
    #expect(contents["東"] == ["東京.txt"])
    #expect(contents["Δ"] == ["δelta.txt"])
    #expect(contents["I"] == ["istanbul.txt"])
    #expect(contents["İ"] == ["İzmir.txt"])
    #expect(contents["\u{10400}"] == ["\u{10428}name.txt"])
    #expect(contents["कि"] == ["किran.txt"])
    #expect(groups.flatMap(\.indexes).sorted() == Array(entries.indices))
}

@Test func sizeGroupingUsesPinnedStrictByteBoundaries() {
    let ranges = ["0 B - 16 KiB", "16 KiB - 1 MiB", "1 MiB - 128 MiB", "128 MiB - 1 GiB", "1 GiB - 5 GiB", "5 GiB +"]
    let thresholds: [Int64] = [16_000, 1_000_000, 128_000_000, 1_000_000_000, 5_000_000_000]
    #expect(FileGrouping.sizeTitle(bytes: 0) == ranges[0])
    for (index, threshold) in thresholds.enumerated() {
        #expect(FileGrouping.sizeTitle(bytes: threshold - 1) == ranges[index])
        #expect(FileGrouping.sizeTitle(bytes: threshold) == ranges[index])
        #expect(FileGrouping.sizeTitle(bytes: threshold + 1) == ranges[index + 1])
    }
    #expect(FileGrouping.sizeTitle(bytes: Int64.max) == ranges.last)
}

@Test func sizeSectionsUseFileMetadataAndNeverTreatDirectoryEntrySizesAsContents() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let folder = try fixture.folder("Folder")
    let package = try fixture.folder("Package.app")
    _ = try fixture.file("Folder/large.txt", contents: String(repeating: "x", count: 32_000))
    let tiny = try fixture.file("tiny.txt", contents: String(repeating: "x", count: 16_000))
    let small = try fixture.file("small.zip", contents: String(repeating: "x", count: 16_001))
    let empty = try fixture.file("empty.txt", contents: "")
    let entries = try [small, folder, tiny, package, empty].map { try FileEntry(url: $0) }
    let groups = FileGrouping.size.sections(in: entries)
    #expect(groups.map(\.title) == ["Not calculated", "0 B - 16 KiB", "16 KiB - 1 MiB"])
    #expect(groups.map(\.indexes) == [[1, 3], [2, 4], [0]])
    #expect(entries[0].size == 16_001)
    #expect(entries[2].size == 16_000)
    #expect(FileGrouping.name.sections(in: entries).first { $0.title == "F" }?.indexes == [1])
}

@Test(arguments: [true, false])
func groupingRetainsTheChosenSortWithinEachSection(_ ascending: Bool) throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let urls = try [fixture.file("apple10.txt"), fixture.folder("appleFolder"), fixture.file("apple2.txt"), fixture.file("zebra.txt")]
    let entries = try urls.map { try FileEntry(url: $0) }
    var options = BrowseOptions()
    options.ascending = ascending
    let arranged = options.arrange(entries)
    let names = FileGrouping.name.sections(in: arranged)
    #expect(names.map(\.title) == ["A", "Z"])
    #expect(names[0].indexes.map { arranged[$0].name } == (ascending
        ? ["appleFolder", "apple2.txt", "apple10.txt"]
        : ["appleFolder", "apple10.txt", "apple2.txt"]))
    let sizes = FileGrouping.size.sections(in: arranged)
    #expect(sizes[0].indexes.map { arranged[$0].name } == ["appleFolder"])
    #expect(sizes[1].indexes.map { arranged[$0].name } == (ascending
        ? ["apple2.txt", "apple10.txt", "zebra.txt"]
        : ["zebra.txt", "apple10.txt", "apple2.txt"]))
    #expect(FileGrouping.none.sections(in: arranged).first?.indexes == Array(arranged.indices))
}

@Test func kindKeepsItsOrderWhileDefaultYearAdoptsPinnedCalendarLabels() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    calendar.firstWeekday = 2
    let today = Date(timeIntervalSince1970: 1_760_486_400)
    let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
    let week = calendar.date(byAdding: .day, value: -7, to: today)!
    let month = calendar.date(byAdding: .month, value: -1, to: today)!
    let dates = [month.addingTimeInterval(-1), month, week, yesterday, today]
    let entries = try dates.enumerated().map { index, date in
        let url = try fixture.file("date\(index).txt")
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        return try FileEntry(url: url)
    }
    let groups = FileGrouping.dateModified.sections(in: entries, direction: .descending, now: today, calendar: calendar)
    #expect(groups.map(\.title) == ["Today", "Yesterday", "Last week", "Last month"])
    #expect(groups.map(\.indexes) == [[4], [3], [2], [0, 1]])
    #expect(FileGrouping.kind.sections(in: entries).map(\.indexes) == [Array(entries.indices)])
    #expect(FileGrouping.kind.sections(in: entries).map(\.title) == [entries[0].kind])
    #expect([FileGrouping.none, .kind, .dateModified].map(\.rawValue) == ["none", "kind", "dateModified"])
}

@Test func savedTabsKeepIndependentGroupingAndDecodeOlderSessions() throws {
    let old = SavedTab(path: "/primary", options: BrowseOptions(), icons: true, companionPath: "/secondary", iconGrouping: "kind")
    let oldData = try JSONEncoder().encode(old)
    let oldObject = try #require(JSONSerialization.jsonObject(with: oldData) as? [String: Any])
    #expect(oldObject["companionIconGrouping"] == nil)
    let decodedOld = try JSONDecoder().decode(SavedTab.self, from: oldData)
    #expect(decodedOld.iconGrouping == "kind")
    #expect(decodedOld.companionIconGrouping == nil)
    var updated = decodedOld
    updated.iconGrouping = "name"
    updated.companionIconGrouping = "size"
    let restored = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(updated))
    #expect(restored.path == "/primary")
    #expect(restored.companionPath == "/secondary")
    #expect(restored.iconGrouping == "name")
    #expect(restored.companionIconGrouping == "size")
    #expect(restored.options == old.options)
}
