import Foundation
import Testing
@testable import ExplorerCore

@Suite("Folder Path grouping")
struct FolderPathGroupingTests {
    @Test func sameBasenameParentsStayDistinctAndEachRecursiveResultBelongsOnce() throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let first = try fixture.folder("one/Shared")
        let second = try fixture.folder("two/Shared")
        let entries = try [fixture.file("two/Shared/same.txt"), fixture.file("one/Shared/same.txt"),
                           fixture.folder("one/Shared/Child"), fixture.file("two/Shared/other.txt")].map { try FileEntry(url: $0) }
        let groups = FileGrouping.folderPath.sections(in: entries)
        #expect(groups.map(\.title) == ["Shared", "Shared"])
        #expect(groups.map(\.subtitle) == [first.path, second.path])
        #expect(groups.map(\.id) == ["folderPath:\(first.path)", "folderPath:\(second.path)"])
        #expect(groups.map(\.indexes) == [[1, 2], [0, 3]])
        #expect(groups.flatMap(\.indexes).sorted() == Array(entries.indices))
        #expect(FileGrouping.folderPath.sections(in: []).isEmpty)

        let reordered = FileGrouping.folderPath.sections(in: Array(entries.reversed()))
        #expect(reordered.map(\.id) == groups.map(\.id))
        let reduced = FileGrouping.folderPath.sections(in: [entries[3], entries[1]])
        #expect(reduced.map(\.id) == groups.map(\.id))
    }

    @Test func headersOrderByFolderNameThenFullPathWithALiteralTieBreak() throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let parents = try ["a/Zulu", "z/Alpha", "two/Shared", "one/Shared", "n/Group02", "n/Group2", "side10/Shared", "side2/Shared"].map { try fixture.folder($0) }
        let entries = try parents.map { parent in
            let url = parent.appendingPathComponent("same.txt")
            try Data([65]).write(to: url)
            return try FileEntry(url: url)
        }
        let groups = FileGrouping.folderPath.sections(in: entries)
        #expect(groups.first?.title == "Alpha")
        #expect(groups.last?.title == "Zulu")
        #expect(groups.filter { $0.title == "Shared" }.map(\.subtitle) == [parents[3].path, parents[7].path, parents[6].path, parents[2].path])
        let tied = groups.filter { $0.title.hasPrefix("Group") }
        #expect(tied.count == 2 && Set(tied.map(\.id)).count == 2)
        #expect(Set(tied.compactMap(\.subtitle)) == Set([parents[4].path, parents[5].path]))
        for leftIndex in entries.indices {
            var rotated = entries
            rotated.swapAt(0, leftIndex)
            #expect(FileGrouping.folderPath.sections(in: rotated).map(\.id) == groups.map(\.id))
        }
        #expect(FileGrouping.folderPath.sections(in: entries, direction: .descending) == Array(groups.reversed()))
    }

    @Test(arguments: [SortField.name, .size, .path], [true, false])
    func headerDirectionKeepsIndependentItemSortAndFolderPriority(_ field: SortField, _ itemAscending: Bool) throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        _ = try fixture.folder("a/Shared")
        _ = try fixture.folder("b/Shared")
        let entries = try [fixture.file("a/Shared/beta10.txt", contents: "ten"), fixture.folder("a/Shared/zFolder"),
                           fixture.file("a/Shared/beta2.txt", contents: "longer content"), fixture.file("b/Shared/first.txt")].map { try FileEntry(url: $0) }
        for foldersFirst in [true, false] {
            var options = BrowseOptions()
            options.sort = field
            options.ascending = itemAscending
            options.foldersFirst = foldersFirst
            let arranged = options.arrange(entries)
            let ascending = FileGrouping.folderPath.sections(in: arranged)
            for direction in FileGroupDirection.allCases {
                let groups = FileGrouping.folderPath.sections(in: arranged, direction: direction)
                #expect(groups == (direction == .ascending ? ascending : Array(ascending.reversed())))
                for group in groups {
                    #expect(group.indexes == group.indexes.sorted())
                    #expect(group.indexes.map { arranged[$0] } == arranged.filter { $0.url.deletingLastPathComponent().path == group.subtitle })
                    if foldersFirst, let index = group.indexes.first, group.indexes.contains(where: { arranged[$0].canBrowse }) {
                        #expect(arranged[index].canBrowse)
                    }
                }
                let shared = try #require(groups.first { $0.indexes.count == 3 })
                if field == .name {
                    let files = shared.indexes.map { arranged[$0] }.filter { !$0.canBrowse }.map(\.name)
                    #expect(files == (itemAscending ? ["beta2.txt", "beta10.txt"] : ["beta10.txt", "beta2.txt"]))
                }
                #expect(groups.flatMap(\.indexes).sorted() == Array(arranged.indices))
                #expect(options.arrange(entries) == arranged)
            }
        }
    }

    @Test func rootsUnicodeDirectoriesAndPackagesUseTheirActualParent() throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let unicode = try fixture.folder("東京 e\u{301} कि")
        let directory = try fixture.folder("東京 e\u{301} कि/Directory.txt")
        let package = try fixture.folder("東京 e\u{301} कि/Package.app")
        let plainFile = try fixture.file("東京 e\u{301} कि/ordinary.app")
        let entries = try [URL(fileURLWithPath: "/", isDirectory: true), URL(fileURLWithPath: "/tmp", isDirectory: true),
                           unicode, directory, package, plainFile].map { try FileEntry(url: $0) }
        #expect(entries[3].isDirectory && entries[4].isPackage && !entries[5].isDirectory)
        let groups = FileGrouping.folderPath.sections(in: entries)
        let root = try #require(groups.first { $0.subtitle == "/" })
        #expect(root.title == "/" && root.id == "folderPath:/" && root.indexes == [0, 1])
        let named = try #require(groups.first { $0.subtitle == unicode.path })
        #expect(named.title == "東京 e\u{301} कि" && named.indexes == [3, 4, 5])
        #expect(groups.first { $0.subtitle == fixture.root.path }?.indexes == [2])
        #expect(groups.flatMap(\.indexes).sorted() == Array(entries.indices))
    }

    @Test func lexicalNormalizationPreservesSymlinkSpellingWithoutRequiringExistingParents() throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        let real = try fixture.folder("Real")
        _ = try fixture.folder("Real/skip")
        let direct = try fixture.file("Real/item.txt")
        let alias = fixture.root.appendingPathComponent("Alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
        let link = fixture.root.appendingPathComponent("link.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: direct)
        let dotted = URL(fileURLWithPath: fixture.root.path + "/Real/./skip/../item.txt", isDirectory: false)
        let entries = try [direct, alias.appendingPathComponent("item.txt"), dotted, link].map { try FileEntry(url: $0) }
        #expect(entries[3].isSymbolicLink)
        let before = FileGrouping.folderPath.sections(in: entries)
        #expect(before.first { $0.subtitle == real.path }?.indexes == [0, 2])
        #expect(before.first { $0.subtitle == alias.path }?.indexes == [1])
        #expect(before.first { $0.subtitle == fixture.root.path }?.indexes == [3])
        try FileManager.default.removeItem(at: fixture.root)
        #expect(FileGrouping.folderPath.sections(in: entries) == before)
    }

    @Test func localPrivatePathAliasesKeepTheirLiteralIdentities() throws {
        let name = "FolderPathAliases-\(UUID().uuidString)"
        let folder = URL(fileURLWithPath: "/tmp/\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("item.txt")
        try Data([65]).write(to: file)
        let entries = try [file, URL(fileURLWithPath: "/private/tmp/\(name)/item.txt", isDirectory: false)].map { try FileEntry(url: $0) }
        let groups = FileGrouping.folderPath.sections(in: entries)
        #expect(groups.count == 2)
        #expect(groups.map(\.title) == [name, name])
        #expect(Set(groups.compactMap(\.subtitle)) == Set(["/tmp/\(name)", "/private/tmp/\(name)"]))
        #expect(Set(groups.map(\.id)).count == 2)
        #expect(groups.flatMap(\.indexes).sorted() == [0, 1])
    }

    @Test func calendarUnitsAndTagIdentitiesKeepTheirExistingBehavior() throws {
        let fixture = try Fixture(); defer { fixture.cleanup() }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 10, day: 29)))
        let dates = [(2000, 1, 3), (2000, 1, 4), (2000, 2, 4), (2001, 2, 4)]
        let entries = try dates.enumerated().map { index, parts in
            let url = try fixture.file("item\(index).txt")
            let date = try #require(calendar.date(from: DateComponents(year: parts.0, month: parts.1, day: parts.2)))
            try FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: url.path)
            let tags = index == 0 ? [FileTag("Untagged"), FileTag("Secondary")] : index == 1 ? [FileTag("Work")] : []
            try FileTags.write(tags, to: url)
            return try FileEntry(url: url)
        }
        let tags = FileGrouping.tags.sections(in: entries)
        #expect(tags.first { $0.id == "tag:Untagged" }?.indexes == [0])
        #expect(tags.first { $0.id == "tag:Work" }?.indexes == [1])
        #expect(tags.first { $0.id == "untagged" }?.indexes == [2, 3])
        #expect(tags.allSatisfy { $0.subtitle == nil })
        for field in [FileGrouping.dateModified, .dateCreated] {
            for unit in FileGroupDateUnit.allCases {
                let expected = unit == .year ? [[0, 1, 2], [3]] : unit == .month ? [[0, 1], [2], [3]] : [[0], [1], [2], [3]]
                let groups = field.sections(in: entries, dateUnit: unit, now: now, calendar: calendar, locale: Locale(identifier: "en_US_POSIX"))
                #expect(groups.map(\.indexes) == expected)
                #expect(groups.allSatisfy { $0.subtitle == nil })
                #expect(field.sections(in: entries, direction: .descending, dateUnit: unit, now: now, calendar: calendar, locale: Locale(identifier: "en_US_POSIX")) == Array(groups.reversed()))
            }
        }
        let kinds = FileGrouping.kind.sections(in: entries)
        #expect(kinds.count == 1)
        #expect(kinds.first?.subtitle == ".txt")
        #expect(kinds.first?.indexes == Array(entries.indices))
        for grouping in [FileGrouping.none, .name, .size] {
            #expect(grouping.sections(in: entries).allSatisfy { $0.subtitle == nil })
        }
    }

    @Test func persistenceAppendsFolderPathWithoutReassigningExistingRawValues() throws {
        let existing = ["none", "kind", "dateModified", "name", "size", "dateCreated", "tags"]
        #expect(FileGrouping.allCases.map(\.rawValue) == existing + ["folderPath"])
        for raw in existing + ["folderPath"] {
            let data = Data("\"\(raw)\"".utf8)
            let grouping = try JSONDecoder().decode(FileGrouping.self, from: data)
            #expect(grouping.rawValue == raw)
            #expect(try JSONEncoder().encode(grouping) == data)
        }
        #expect(!FileGrouping.folderPath.isDate && !FileGrouping.tags.isDate)
        #expect(FileGrouping.dateCreated.isDate && FileGrouping.dateModified.isDate)
        #expect(FileGroupDateUnit.allCases.map(\.rawValue) == ["year", "month", "day"])
        let tab = SavedTab(path: nil, options: BrowseOptions(), icons: true, iconGrouping: "folderPath", groupDirection: "descending", groupDateUnit: "month")
        let restored = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(tab))
        #expect(restored.iconGrouping == "folderPath" && restored.groupDirection == "descending" && restored.groupDateUnit == "month")
    }
}
