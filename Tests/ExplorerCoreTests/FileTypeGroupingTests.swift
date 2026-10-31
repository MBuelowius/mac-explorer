import Foundation
import Testing
@testable import ExplorerCore

private func typeSnapshot(_ name: String, kind: String = "Document", directory: Bool = false,
                          package: Bool = false, symlink: Bool = false, size: Int64 = 10,
                          tags: [FileTag] = []) -> FileEntry {
    let url = URL(fileURLWithPath: "/synthetic/\(name)", isDirectory: directory)
    return FileEntry(url: url, id: name, name: name, isDirectory: directory, isPackage: package,
                     isSymbolicLink: symlink, isPlaceholder: false, size: size,
                     modified: Date(timeIntervalSince1970: 0), created: Date(timeIntervalSince1970: 0),
                     kind: kind, typeIdentifier: "public.data", tags: tags)
}

@Suite("File type grouping")
struct FileTypeGroupingTests {
    @Test func extensionsSeparateEqualKindsAndShareFirstLocalizedHeader() throws {
        let entries = [typeSnapshot("first.TXT", kind: "Textdokument"),
                       typeSnapshot("second.md", kind: "Textdokument"),
                       typeSnapshot("third.txt", kind: "Other description")]
        let groups = FileGrouping.kind.sections(in: entries)
        #expect(groups.count == 2)
        let text = try #require(groups.first { $0.id == ".txt" })
        #expect(text.title == "Textdokument")
        #expect(text.subtitle == ".TXT")
        #expect(text.indexes == [0, 2])
        #expect(groups.first { $0.id == ".md" }?.indexes == [1])
        let reordered = FileGrouping.kind.sections(in: [entries[2], entries[1], entries[0]])
        #expect(Set(reordered.map(\.id)) == Set(groups.map(\.id)))
    }

    @Test func directoriesUseKindRegardlessOfSuffixOrNativeNavigationFlags() throws {
        let entries = [typeSnapshot("First.txt", kind: "Folder", directory: true),
                       typeSnapshot("Second.md", kind: "Folder", directory: true, symlink: true),
                       typeSnapshot("App.app", kind: "Application", directory: true, package: true),
                       typeSnapshot("link.txt", kind: "Symbolic link", symlink: true)]
        let groups = FileGrouping.kind.sections(in: entries)
        let folders = try #require(groups.first { $0.id == "Folder" })
        #expect(folders.indexes == [0, 1] && folders.subtitle == nil)
        #expect(groups.first { $0.id == "Application" }?.indexes == [2])
        #expect(groups.first { $0.id == ".txt" }?.indexes == [3])
        #expect(entries[1].canBrowse && entries[1].isSymbolicLink)
        #expect(!entries[2].canBrowse && entries[2].isPackage)
        #expect(!entries[3].canBrowse && entries[3].isSymbolicLink)
    }

    @Test func missingAndEmptyExtensionsKeepTheirHeadersWithoutInventedLabels() throws {
        let entries = [typeSnapshot("README", kind: "File"), typeSnapshot("LICENSE", kind: "Other"),
                       typeSnapshot("trailing.", kind: "File")]
        let groups = FileGrouping.kind.sections(in: entries)
        let missing = try #require(groups.first { $0.id == " " })
        let empty = try #require(groups.first { $0.id == "" })
        #expect(groups.count == 2)
        #expect(missing.title == "File" && missing.subtitle == nil && missing.indexes == [0, 1])
        #expect(empty.title == "File" && empty.subtitle == "" && empty.indexes == [2])
        #expect(FileGrouping.kind.sections(in: []).isEmpty)
    }

    @Test(arguments: [true, false])
    func groupDirectionPreservesIndependentItemOrder(_ itemAscending: Bool) throws {
        let entries = [typeSnapshot("beta10.txt"), typeSnapshot("beta2.txt"),
                       typeSnapshot("alpha.md", kind: "Archive"), typeSnapshot("zeta.pdf", kind: "Zoo"),
                       typeSnapshot("directory.txt", kind: "Folder", directory: true)]
        var options = BrowseOptions()
        options.sort = .name
        options.ascending = itemAscending
        let arranged = options.arrange(entries)
        let ascending = FileGrouping.kind.sections(in: arranged)
        let descending = FileGrouping.kind.sections(in: arranged, direction: .descending)
        #expect(ascending.map(\.id) == ["Folder", ".md", ".txt", ".pdf"])
        #expect(descending == Array(ascending.reversed()))
        #expect(descending.last?.id == "Folder")
        let text = try #require(ascending.first { $0.id == ".txt" })
        #expect(text.indexes.map { arranged[$0].name } ==
                (itemAscending ? ["beta2.txt", "beta10.txt"] : ["beta10.txt", "beta2.txt"]))
        #expect(ascending.flatMap(\.indexes).sorted() == Array(arranged.indices))
        #expect(options.arrange(entries) == arranged)
    }

    @Test func otherCriteriaAndPersistedChoicesRemainIndependent() {
        let entries = [typeSnapshot("alpha.txt", tags: [FileTag("Work")]),
                       typeSnapshot("alpha.md", tags: [FileTag("Work")])]
        for grouping in [FileGrouping.none, .name, .size, .tags, .folderPath, .dateCreated, .dateModified] {
            let groups = grouping.sections(in: entries, now: Date(timeIntervalSince1970: 0))
            #expect(groups.count == 1)
            #expect(groups.first?.indexes == [0, 1])
        }
        #expect(FileGrouping.allCases.map(\.rawValue) ==
                ["none", "kind", "dateModified", "name", "size", "dateCreated", "tags", "folderPath"])
        #expect(SortField.kind.rawValue == "kind")
        #expect(FileGroupDateUnit.allCases.map(\.rawValue) == ["year", "month", "day"])
    }
}
