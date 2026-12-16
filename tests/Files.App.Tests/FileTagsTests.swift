// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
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
        #expect(shown[0].uid == work.uid && shown[0].color == FileTagsHelper.color(forFinderLabel: 6))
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

    @Test func retaggingReplacesInPlaceAndRemoves() {
        #expect(FileTagsHelper.retagged(["Red\n6", "work\n6", "Blue\n4"], from: "Work", to: "Job\n4") == ["Red\n6", "Job\n4", "Blue\n4"])
        #expect(FileTagsHelper.retagged(["Work\n6", "job\n0"], from: "Work", to: "Job\n4") == ["Job\n4"])
        #expect(FileTagsHelper.retagged(["Work\n6", "Red\n6"], from: "Work", to: nil) == ["Red\n6"])
        #expect(FileTagsHelper.retagged(["Red\n6"], from: "Work", to: nil) == ["Red\n6"])
    }

    @Test func settingsEditsRetagFilesOnlyWhenFinderSeesAChange() {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = FileTagsSettingsService(directory: directory)
        settings.fileTagList = [
            TagViewModel(name: "Home", color: "#0072BD", uid: "home"),
            TagViewModel(name: "Work", color: "#D95319", uid: "work"),
            TagViewModel(name: "Photos", color: "#EDB120", uid: "photos"),
            TagViewModel(name: "Important", color: "#77AC30", uid: "important")
        ]
        var retags: [String] = []
        let viewModel = TagsViewModel(fileTagsSettingsService: settings) { retags.append("\($0)>\($1 ?? "nil")") }
        let work = viewModel.tags[1]

        viewModel.beginEdit(work)
        viewModel.renameTextChanged("Home")
        #expect(!work.isNameValid && !work.canCommit)
        viewModel.renameTextChanged("Job.")
        #expect(!work.isNameValid)
        viewModel.renameTextChanged("Job")
        viewModel.commitChanges()
        #expect(settings.fileTagList[1].name == "Job" && viewModel.tags[1] === work && !work.isEditing)

        viewModel.editExistingTag(viewModel.tags[1], "Job", "#FFFD796B")
        viewModel.deleteExistingTag(viewModel.tags[1])
        #expect(retags == ["Work>Job\n6", "Job>nil"])
        #expect(settings.fileTagList.map(\.name) == ["Home", "Photos", "Important"])

        viewModel.addTag()
        viewModel.newTagNameChanged(".x")
        #expect(!viewModel.newTag.canCommit)
        viewModel.newTagNameChanged("Fresh")
        viewModel.saveNewTag()
        #expect(viewModel.tags.last?.tag.name == "Fresh" && FileTagsHelper.finderLabel(forColor: viewModel.newTag.color) > 0)
    }

    @Test func finderLabelsAndAttachedTagsAreAvailableWithoutInventingColors() {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let defaults = FileTagsSettingsService(directory: directory).fileTagList
        #expect(defaults.compactMap(\.name) == NSWorkspace.shared.fileLabels.dropFirst().filter { !$0.isEmpty })
        let tags = FileTagsContextMenu.menuTags(definitions: defaults, attached: ["External\n0", "external\n0"])
        #expect(tags.count == defaults.count + 1)
        #expect(FileTagsContextMenu.toggled([], tags[0], add: true) == ["External\n0"])
    }
}
