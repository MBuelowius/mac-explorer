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
        #expect(AdvancedViewModel.startupState(.requiresApproval) == (false, false))
    }
}
