// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

@MainActor
struct FolderSearchTests {
    @Test func plainTextMatchesNamesAndEveryContentWord() throws {
        let string = FolderSearch.spotlightQueryString(for: "q3 \"draft\"")
        #expect(string == #"kMDItemFSName == "*q3 \"draft\"*"cd || (kMDItemTextContent == "q3*"cdw && kMDItemTextContent == "\"draft\"*"cdw)"#)
        let predicate = try #require(NSPredicate(fromMetadataQueryString: string))
        #expect(predicate.predicateFormat.contains("kMDItemTextContent"))
    }

    @Test func dollarPrefixPassesRawSpotlightSyntax() {
        #expect(FolderSearch.spotlightQueryString(for: "$kMDItemContentType == \"public.plain-text\"") == "kMDItemContentType == \"public.plain-text\"")
    }

    // /tmp is outside the Spotlight index, so this and the walk test exercise only the fallback path.
    @Test func temporaryFolderIsNotIndexedAndIsWalked() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(component: UUID().uuidString)
        let nested = root.appending(component: "Sub/Deeper")
        try manager.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        for url in [nested.appending(component: "Quarterly Report.txt"), root.appending(component: "report-2.md"), root.appending(component: "other.txt")] {
            try Data().write(to: url)
        }
        #expect(await FolderSearch.isIndexed(URL(fileURLWithPath: root.realPath)) == false)

        let search = FolderSearch()
        search.query = "REPORT"
        search.folder = root.path
        var ticked = 0
        search.searchTick = { ticked += $0.count }
        let names = await search.searchAsync().compactMap(\.itemNameRaw).sorted()
        #expect(names == ["Quarterly Report.txt", "report-2.md"])
        #expect(ticked >= 1)

        let limited = FolderSearch()
        limited.query = "report"
        limited.folder = root.path
        limited.maxItemCount = 1
        #expect(await limited.searchAsync().count == 1)
    }
}
