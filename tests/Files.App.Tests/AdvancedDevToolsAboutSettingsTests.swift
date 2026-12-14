// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import ServiceManagement
import Testing
@testable import FilesApp

@MainActor
struct AdvancedDevToolsAboutSettingsTests {
    private func withHost(_ body: (Ioc, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory), directory)
    }

    private func advanced(_ host: Ioc) -> AdvancedViewModel {
        AdvancedViewModel(userSettingsService: host.getRequiredService(IUserSettingsService.self),
                          fileTagsSettingsService: host.getRequiredService(IFileTagsSettingsService.self),
                          commands: host.getRequiredService(ICommandManager.self))
    }

    @Test func exportedSettingsImportBack() throws {
        try withHost { host, directory in
            let viewModel = advanced(host)
            let folders = host.getRequiredService(IFoldersSettingsService.self)
            let tags = host.getRequiredService(IFileTagsSettingsService.self)
            folders.openFilesWithSingleClick = .always
            tags.createNewTag("Exported", color: "#FF112233")
            let archive = directory.appending(path: "settings.zip")
            try viewModel.exportSettings(to: archive)

            folders.openFilesWithSingleClick = .never
            tags.deleteTag(tags.getTagsByName("Exported")[0].uid!)
            try viewModel.importSettings(from: archive)
            #expect(folders.openFilesWithSingleClick == .always)
            #expect(tags.getTagsByName("Exported").count == 1)

            try Data("not a zip".utf8).write(to: archive)
            #expect(throws: (any Error).self) { try viewModel.importSettings(from: archive) }
        }
    }

    @Test func loginItemStatusMapsToStartupState() {
        #expect(AdvancedViewModel.startupState(.enabled) == (true, true))
        #expect(AdvancedViewModel.startupState(.notRegistered) == (true, false))
        #expect(AdvancedViewModel.startupState(.notFound) == (true, false))
        #expect(AdvancedViewModel.startupState(.requiresApproval) == (false, false))
    }

    @Test func ideEditsValidateAndSaveOnlyOnSave() throws {
        try withHost { host, _ in
            let settings = host.getRequiredService(IDevToolsSettingsService.self)
            settings.idePath = "/bin/sh"
            settings.ideName = "Shell"
            let viewModel = DevToolsViewModel(devToolsSettingsService: settings)
            viewModel.doStartEditingIDE()
            viewModel.idePath = "/no/such/ide"
            viewModel.ideName = ""
            #expect(!viewModel.isIDEPathValid && !viewModel.isIDENameValid && !viewModel.canSaveIDEChanges)
            viewModel.doCancelIDEChanges()
            #expect(viewModel.idePath == "/bin/sh" && viewModel.canSaveIDEChanges)
            viewModel.doStartEditingIDE()
            viewModel.idePath = "ls"
            #expect(viewModel.isIDEPathValid)
            viewModel.doSaveIDEChanges()
            #expect(settings.idePath == "ls" && settings.ideName == "Shell")
            viewModel.selectedOpenInIDEOption = viewModel.openInIDEOptions[1].1
            #expect(settings.openInIDEOption == .allLocations)
        }
    }

    @Test func aboutNamesThisAppAndKeepsTheUserIDOutOfBugReports() throws {
        try withHost { host, _ in
            let viewModel = AboutViewModel(generalSettingsService: host.getRequiredService(IGeneralSettingsService.self),
                                           commands: host.getRequiredService(ICommandManager.self))
            #expect(viewModel.appName == "Mac Explorer")
            #expect(viewModel.getVersionsQueryString().contains(viewModel.getWindowsVersion()))
            #expect(!viewModel.getVersionsQueryString().contains(viewModel.getUserID()))
        }
    }
}
