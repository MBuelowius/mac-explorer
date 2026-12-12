// Copyright (c) Files Community
// Licensed under the MIT License.

struct ToggleShowFileExtensionsAction: IToggleAction {
    unowned let ioc: Ioc

    private var folders: any IFoldersSettingsService { ioc.getRequiredService(IFoldersSettingsService.self) }

    var label: String { "ShowFileExtensions".getLocalizedResource() }

    var description: String { "ToggleShowFileExtensionsDescription".getLocalizedResource() }

    var category: ActionCategory { .show }

    var isOn: Bool { folders.showFileExtensions }

    func executeAsync(_ parameter: Any?) async throws {
        folders.showFileExtensions = !isOn
    }
}
