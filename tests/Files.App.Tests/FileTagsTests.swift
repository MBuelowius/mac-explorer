// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

@MainActor
struct FileTagsTests {
    @Test func definitionColoursMapToDistinctFinderLabels() {
        // Home, Work, Photos, Important defaults -> Blue, Red, Orange, Green.
        #expect(["#0072BD", "#FFD95319", "#EDB120", "#77AC30"].map(FileTagsHelper.finderLabel(forColor:)) == [4, 6, 7, 2])
        #expect(FileTagsHelper.finderLabel(forColor: "#FF9EA3A1") == 1)
        #expect(FileTagsHelper.finderLabel(forColor: "not a colour") == 0)
    }

    @Test func finderTagsRoundTripThroughTheAttribute() throws {
        let url = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        try Data().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let work = TagViewModel(name: "Work", color: "#FFD95319", uid: "w")
        try FileTagsHelper.writeFileTag(url.path, [FileTagsHelper.finderTag(work), "Custom\n4"])
        #expect(try FileTagsHelper.readFileTag(url.path) == ["Work\n6", "Custom\n4"])
        #expect(try url.resourceValues(forKeys: [.tagNamesKey]).tagNames == ["Work", "Custom"])

        let shown = FileTagsHelper.tagViewModels(try FileTagsHelper.readFileTag(url.path), definitions: [work])
        #expect(shown[0] === work)
        #expect(shown[1].name == "Custom" && shown[1].color == "#FF67B2FE")

        try FileTagsHelper.writeFileTag(url.path, [])
        #expect(try FileTagsHelper.readFileTag(url.path).isEmpty)
    }

    @Test func toggleAddsOnceAndRemovesByName() {
        let home = TagViewModel(name: "Home", color: "#0072BD", uid: "h")
        #expect(FileTagsContextMenu.toggled(["Red\n6"], home, add: true) == ["Red\n6", "Home\n4"])
        #expect(FileTagsContextMenu.toggled(["home\n0"], home, add: true) == ["home\n0"])
        #expect(FileTagsContextMenu.toggled(["HOME\n2", "Red\n6"], home, add: false) == ["Red\n6"])
    }
}
