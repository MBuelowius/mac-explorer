// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct ToggleDotFilesSettingAction: IToggleAction {
    unowned let ioc: Ioc

    private var folders: any IFoldersSettingsService { ioc.getRequiredService(IFoldersSettingsService.self) }

    var label: String { "ShowDotFiles".getLocalizedResource() }

    var description: String { "ToggleDotFilesSettingDescription".getLocalizedResource() }

    var category: ActionCategory { .show }

    var isOn: Bool { folders.showDotFiles }

    func executeAsync(_ parameter: Any?) async throws {
        folders.showDotFiles = !isOn
    }
}
