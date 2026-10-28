import Foundation
import Darwin
import Testing
@testable import ExplorerCore

@Test(arguments: [true, false])
func creationDateSortUsesBirthTimeAndKeepsFoldersFirst(_ ascending: Bool) throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let urls = try [fixture.folder("Folder2"), fixture.folder("Folder10"), fixture.file("Early.txt"), fixture.file("Late.txt")]
    let dates = [1_300_000_000.0, 1_400_000_000, 1_200_000_000, 1_500_000_000].map(Date.init(timeIntervalSince1970:))
    for (index, url) in urls.enumerated() {
        try FileManager.default.setAttributes([
            .creationDate: dates[index],
            .modificationDate: Date(timeIntervalSince1970: 1_900_000_000 - Double(index) * 86400)
        ], ofItemAtPath: url.path)
    }
    let entries = try urls.map { try FileEntry(url: $0) }
    #expect(entries.map(\.created) == dates)
    var options = BrowseOptions()
    options.sort = .created
    options.ascending = ascending
    #expect(options.arrange(Array(entries.reversed())).map(\.name) == (ascending
        ? ["Folder2", "Folder10", "Early.txt", "Late.txt"]
        : ["Folder10", "Folder2", "Late.txt", "Early.txt"]))
    options.foldersFirst = false
    #expect(options.arrange(entries).map(\.name) == (ascending
        ? ["Early.txt", "Folder2", "Folder10", "Late.txt"]
        : ["Late.txt", "Folder10", "Folder2", "Early.txt"]))
}

@Test(arguments: [true, false])
func tagSortUsesNaturalFirstNameIgnoresColorAndKeepsEmptyTagsLast(_ ascending: Bool) throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let tagged: [(String, [FileTag])] = [
        ("z-multi.txt", [FileTag("Project10", color: 6), FileTag("Project2", color: 2)]),
        ("a-multi.txt", [FileTag("Project2", color: 4), FileTag("Project10", color: 3)]),
        ("b-extra.txt", [FileTag("Project2"), FileTag("Project30")]),
        ("c-single.txt", [FileTag("Project2")]),
        ("later.txt", [FileTag("Project10")]),
        ("first.txt", [FileTag("Project1")]),
        ("untagged10.txt", []), ("untagged2.txt", [])
    ]
    var entries: [FileEntry] = []
    for (name, tags) in tagged {
        let url = try fixture.file(name)
        try FileTags.write(tags, to: url)
        entries.append(try FileEntry(url: url))
    }
    let blank = try fixture.file("untagged3.txt")
    // External Finder metadata can contain blank names that our tag editor does not write.
    let data = try PropertyListSerialization.data(fromPropertyList: [" \n0"], format: .binary, options: 0)
    let result = data.withUnsafeBytes { setxattr(blank.path, "com.apple.metadata:_kMDItemUserTags", $0.baseAddress, data.count, 0, XATTR_NOFOLLOW) }
    #expect(result == 0)
    entries.append(try FileEntry(url: blank))
    var options = BrowseOptions()
    options.sort = .tags
    options.ascending = ascending
    let expected = ascending
        ? ["first.txt", "a-multi.txt", "b-extra.txt", "c-single.txt", "z-multi.txt", "later.txt", "untagged2.txt", "untagged3.txt", "untagged10.txt"]
        : ["later.txt", "z-multi.txt", "c-single.txt", "b-extra.txt", "a-multi.txt", "first.txt", "untagged10.txt", "untagged3.txt", "untagged2.txt"]
    #expect(options.arrange(entries).map(\.name) == expected)
    #expect(options.arrange(Array(entries.reversed())).map(\.name) == expected)
}

@Test(arguments: [true, false])
func tagSortKeepsUntaggedFoldersAheadOfTaggedFiles(_ ascending: Bool) throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let folder = try fixture.folder("Folder")
    let first = try fixture.file("First.txt")
    let last = try fixture.file("Last.txt")
    try FileTags.write([FileTag("Tag2")], to: first)
    try FileTags.write([FileTag("Tag10")], to: last)
    let entries = try [last, folder, first].map { try FileEntry(url: $0) }
    var options = BrowseOptions()
    options.sort = .tags
    options.ascending = ascending
    let files = ascending ? ["First.txt", "Last.txt"] : ["Last.txt", "First.txt"]
    #expect(options.arrange(entries).map(\.name) == ["Folder"] + files)
    options.foldersFirst = false
    #expect(options.arrange(entries).map(\.name) == files + ["Folder"])
}

@Test(arguments: [true, false])
func fullPathSortUsesNaturalParentAndFileNamesWithoutResolvingLinks(_ ascending: Bool) throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let parent = try fixture.folder("Folder2")
    _ = try fixture.folder("Folder10")
    let file2 = try fixture.file("Folder2/z2.txt")
    let file10 = try fixture.file("Folder2/z10.txt")
    let other = try fixture.file("Folder10/a.txt")
    let alias = fixture.root.appendingPathComponent("Alias")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: parent)
    let linkedFile = alias.appendingPathComponent("z2.txt")
    let entries = try [other, file10, linkedFile, file2].map { try FileEntry(url: $0) }
    var options = BrowseOptions()
    options.sort = .path
    options.ascending = ascending
    let expected = [linkedFile, file2, file10, other].map { $0.standardizedFileURL.path }
    #expect(options.arrange(entries).map { $0.url.standardizedFileURL.path } == (ascending ? expected : Array(expected.reversed())))

    let directories = try [parent, fixture.root.appendingPathComponent("Folder10")].map { try FileEntry(url: $0) }
    let arranged = options.arrange(entries + directories)
    #expect(arranged.prefix(2).allSatisfy { $0.canBrowse })
    #expect(arranged.prefix(2).map(\.name) == (ascending ? ["Folder2", "Folder10"] : ["Folder10", "Folder2"]))
    options.foldersFirst = false
    #expect(options.arrange(entries + directories).first?.url.standardizedFileURL.path == (ascending ? linkedFile : other).standardizedFileURL.path)
}

@Test(arguments: SortField.allCases, [true, false])
func recursiveDuplicateNamesHaveDeterministicPathTieBreaks(_ field: SortField, _ ascending: Bool) async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    _ = try fixture.folder("Section2")
    _ = try fixture.folder("Section10")
    let first = try fixture.file("Section2/match2.txt")
    let duplicate = try fixture.file("Section10/match2.txt")
    let laterName = try fixture.file("Section2/match10.txt")
    let urls = [first, duplicate, laterName]
    for url in urls {
        try FileManager.default.setAttributes([
            .creationDate: Date(timeIntervalSince1970: 1_300_000_000),
            .modificationDate: Date(timeIntervalSince1970: 1_500_000_000)
        ], ofItemAtPath: url.path)
        try FileTags.write([FileTag("Tag2")], to: url)
    }
    var options = BrowseOptions()
    options.sort = field
    options.ascending = ascending
    options.recursive = true
    options.query = "match"
    let ordered = field == .path ? [first, laterName, duplicate] : [first, duplicate, laterName]
    let expected = (ascending ? ordered : Array(ordered.reversed())).map { $0.standardizedFileURL.path }
    let entries = try urls.map { try FileEntry(url: $0) }
    #expect(options.arrange(entries).map { $0.url.standardizedFileURL.path } == expected)
    #expect(options.arrange(Array(entries.reversed())).map { $0.url.standardizedFileURL.path } == expected)
    let snapshots = Snapshots()
    try await DirectoryReader().read(fixture.root, options: options) { await snapshots.add($0) }
    #expect(await snapshots.last.map { $0.url.standardizedFileURL.path } == expected)
}

@Test func savedSortFieldsKeepLegacyRawValuesAndRoundTripNewChoices() throws {
    for raw in ["name", "modified", "kind", "size"] {
        let legacy = Data(#"{"showHidden":false,"foldersFirst":true,"sort":"\#(raw)","ascending":false,"query":"","recursive":false,"kind":"All Kinds"}"#.utf8)
        let options = try JSONDecoder().decode(BrowseOptions.self, from: legacy)
        #expect(options.sort.rawValue == raw)
        #expect(!options.ascending)
    }
    for field in [SortField.created, .tags, .path] {
        var options = BrowseOptions()
        options.sort = field
        options.ascending = false
        #expect(try JSONDecoder().decode(BrowseOptions.self, from: JSONEncoder().encode(options)) == options)
    }
}
