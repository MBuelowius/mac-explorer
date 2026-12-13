// Copyright (c) Files Community
// Licensed under the MIT License.

struct ToggleShowHiddenItemsAction: IToggleAction {
    unowned let ioc: Ioc

    private var folders: any IFoldersSettingsService { ioc.getRequiredService(IFoldersSettingsService.self) }

    var label: String { "HiddenItems".getLocalizedResource() }

    var description: String { "ToggleShowHiddenItemsDescription".getLocalizedResource() }

    var category: ActionCategory { .show }

    // macOS: Cmd+H hides the app -> Cmd+Shift+., Finder's Show Hidden Files.
    var hotKey: HotKey { HotKey(.oemPeriod, .ctrlShift) }

    var isOn: Bool { folders.showHiddenItems }

    func executeAsync(_ parameter: Any?) async throws {
        folders.showHiddenItems = !isOn
    }
}
