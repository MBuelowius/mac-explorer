import Foundation
import Testing
@testable import ExplorerCore

private func tagGroupingEntry(_ url: URL, tags: [FileTag]) throws -> FileEntry {
    try FileTags.write(tags, to: url)
    let entry = try FileEntry(url: url)
    try #require(entry.tags == tags)
    return entry
}

@Test func tagGroupingUsesOnlyTheFirstStoredNameAndIgnoresColor() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let entries = try [
        tagGroupingEntry(fixture.file("firstZulu.txt"), tags: [FileTag("Zulu", color: 6), FileTag("Alpha")]),
        tagGroupingEntry(fixture.file("firstAlpha.txt"), tags: [FileTag("Alpha"), FileTag("Zulu")]),
        tagGroupingEntry(fixture.file("otherColor.txt"), tags: [FileTag("Zulu", color: 4)]),
        tagGroupingEntry(fixture.file("noTags.txt"), tags: []),
        tagGroupingEntry(fixture.file("namedUntagged.txt"), tags: [FileTag("Untagged")])
    ]
    for direction in FileGroupDirection.allCases {
        let groups = FileGrouping.tags.sections(in: entries, direction: direction)
        #expect(groups.count == 4)
        #expect(groups.first { $0.title == "Zulu" }?.indexes == [0, 2])
        #expect(groups.first { $0.title == "Alpha" }?.indexes == [1])
        let untagged = try #require(groups.first { $0.indexes == [3] })
        let named = try #require(groups.first { $0.indexes == [4] })
        #expect(untagged.title == NSLocalizedString("Untagged", comment: ""))
        #expect(named.title == "Untagged")
        #expect(untagged.id != named.id)
        #expect(Set(groups.map(\.id)).count == groups.count)
        #expect(groups.flatMap(\.indexes).sorted() == Array(entries.indices))
    }
    #expect(entries[0].tags.map(\.name) == ["Zulu", "Alpha"])
    #expect(FileGrouping.tags.sections(in: []).isEmpty)
}

@Test func tagHeadersPreserveCompleteUnicodeNamesAndOrderUntaggedNormally() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let names = ["Alpha", "Zulu", "Étiquette", "東京", "कि", "\u{10428}name", "tag:Zulu", "untagged", "alpha"]
    var entries = try names.enumerated().map { index, name in
        try tagGroupingEntry(fixture.file("tag\(index).txt"), tags: [FileTag(name)])
    }
    entries.append(try tagGroupingEntry(fixture.file("noTags.txt"), tags: []))
    let ascending = FileGrouping.tags.sections(in: entries)
    let descending = FileGrouping.tags.sections(in: entries, direction: .descending)
    #expect(Set(ascending.map(\.title)) == Set(names + [NSLocalizedString("Untagged", comment: "")]))
    #expect(ascending.count == names.count + 1)
    for (index, name) in names.enumerated() {
        #expect(ascending.first { $0.title == name }?.indexes == [index])
    }
    for (left, right) in zip(ascending, ascending.dropFirst()) {
        #expect(left.title.localizedStandardCompare(right.title) != .orderedDescending)
    }
    #expect(descending == Array(ascending.reversed()))
    #expect(ascending.flatMap(\.indexes).sorted() == Array(entries.indices))
}

@Test(arguments: [SortField.name, .size, .tags], [true, false])
func tagGroupingRetainsIndependentItemSortAndFolderPriority(_ sort: SortField, _ itemAscending: Bool) throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let entries = try [
        tagGroupingEntry(fixture.file("beta10.txt", contents: "ten"), tags: [FileTag("Work"), FileTag("Alpha")]),
        tagGroupingEntry(fixture.folder("zFolder"), tags: [FileTag("Work")]),
        tagGroupingEntry(fixture.file("beta2.txt", contents: "two words"), tags: [FileTag("Work"), FileTag("Beta")]),
        tagGroupingEntry(fixture.file("other.txt"), tags: [FileTag("Other")])
    ]
    for foldersFirst in [true, false] {
        var options = BrowseOptions()
        options.sort = sort
        options.ascending = itemAscending
        options.foldersFirst = foldersFirst
        let arranged = options.arrange(entries)
        for direction in FileGroupDirection.allCases {
            let groups = FileGrouping.tags.sections(in: arranged, direction: direction)
            #expect(groups.map(\.title) == (direction == .ascending ? ["Other", "Work"] : ["Work", "Other"]))
            let work = try #require(groups.first { $0.title == "Work" })
            let first = try #require(work.indexes.first)
            #expect(work.indexes.map { arranged[$0] } == arranged.filter { $0.tags.first?.name == "Work" })
            #expect(work.indexes == work.indexes.sorted())
            if foldersFirst { #expect(arranged[first].canBrowse) }
            if sort == .name {
                let files = work.indexes.map { arranged[$0] }.filter { !$0.canBrowse }.map(\.name)
                #expect(files == (itemAscending ? ["beta2.txt", "beta10.txt"] : ["beta10.txt", "beta2.txt"]))
                if !foldersFirst { #expect(arranged[first].canBrowse == !itemAscending) }
            }
            #expect(groups.flatMap(\.indexes).sorted() == Array(arranged.indices))
            #expect(options.arrange(entries) == arranged)
        }
    }
}

@Test func tagSectionIDsSurviveDirectionInputOrderColorAndMembershipChanges() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let urls = try [fixture.file("first.txt"), fixture.file("second.txt"), fixture.file("none.txt"), fixture.file("named.txt")]
    let entries = try [
        tagGroupingEntry(urls[0], tags: [FileTag("Zulu", color: 6), FileTag("Alpha")]),
        tagGroupingEntry(urls[1], tags: [FileTag("Alpha")]),
        tagGroupingEntry(urls[2], tags: []),
        tagGroupingEntry(urls[3], tags: [FileTag("Untagged")])
    ]
    let original = FileGrouping.tags.sections(in: entries)
    let ids = original.map(\.id)
    let changedFirst = try tagGroupingEntry(urls[0], tags: [FileTag("Zulu", color: 4), FileTag("Secondary")])
    let extra = try tagGroupingEntry(fixture.file("extra.txt"), tags: [FileTag("Zulu")])
    let changed = [entries[3], entries[2], extra, entries[1], changedFirst]
    for direction in FileGroupDirection.allCases {
        let groups = FileGrouping.tags.sections(in: changed, direction: direction)
        #expect(groups.map(\.id) == (direction == .ascending ? ids : Array(ids.reversed())))
        #expect(groups.first { $0.title == "Zulu" }?.indexes == [2, 4])
        #expect(groups.flatMap(\.indexes).sorted() == Array(changed.indices))
    }
    let remaining = FileGrouping.tags.sections(in: [entries[2], changedFirst])
    #expect(remaining.map(\.id) == original.filter { $0.indexes == [2] || $0.title == "Zulu" }.map(\.id))
}

@Test func tagGroupingAppendsACodableChoiceWithoutChangingDateUnits() throws {
    #expect(FileGrouping.allCases.map(\.rawValue) == ["none", "kind", "dateModified", "name", "size", "dateCreated", "tags", "folderPath"])
    #expect(try JSONDecoder().decode(FileGrouping.self, from: JSONEncoder().encode(FileGrouping.tags)) == .tags)
    #expect(!FileGrouping.tags.isDate)
    #expect(FileGrouping.dateCreated.isDate)
    #expect(FileGrouping.dateModified.isDate)
    #expect(FileGroupDateUnit.allCases.map(\.rawValue) == ["year", "month", "day"])
}
