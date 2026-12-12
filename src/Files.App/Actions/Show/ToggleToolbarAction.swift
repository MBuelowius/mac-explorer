// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct ToggleToolbarAction: IToggleAction {
    unowned let ioc: Ioc

    private var appearance: any IAppearanceSettingsService { ioc.getRequiredService(IAppearanceSettingsService.self) }

    var label: String { "ToggleToolbar".getLocalizedResource() }

    var description: String { "ToggleToolbarDescription".getLocalizedResource() }

    var category: ActionCategory { .show }

    var hotKey: HotKey { HotKey(.b, .ctrlShift) }

    var isOn: Bool { appearance.showToolbar }

    func executeAsync(_ parameter: Any?) async throws {
        appearance.showToolbar = !isOn
    }
}
