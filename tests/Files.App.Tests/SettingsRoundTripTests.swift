// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

@Test @MainActor func settingsRoundTrip() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }

    let original = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
    let folders = original.getRequiredService(IFoldersSettingsService.self)
    folders.openFilesWithSingleClick = .always

    let data = try Data(contentsOf: directory.appending(path: "user_settings.json"))
    let values = try JSONDecoder().decode([String: Int].self, from: data)
    #expect(values["OpenFilesWithSingleClick"] == 3)
    #expect(values["ShowHiddenItems"] == nil)

    let reloaded = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
    let reloadedFolders = reloaded.getRequiredService(IFoldersSettingsService.self)
    #expect(reloadedFolders.openFilesWithSingleClick == .always)
    #expect(reloadedFolders.showHiddenItems == false)
}
