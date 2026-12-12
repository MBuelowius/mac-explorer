// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct ToggleDualPaneAction: IToggleAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var general: any IGeneralSettingsService { ioc.getRequiredService(IGeneralSettingsService.self) }

    var label: String { "ToggleDualPane".getLocalizedResource() }

    var description: String { "ToggleDualPaneDescription".getLocalizedResource() }

    var category: ActionCategory { .dualPane }

    var hotKey: HotKey { HotKey(.s, .ctrlShift) }

    var isExecutable: Bool {
        content.isMultiPaneAvailable || content.isMultiPaneActive
    }

    var isOn: Bool { content.isMultiPaneActive }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage, let holder = page.paneHolder else { return }
        if isOn {
            holder.closeOtherPane()
        } else {
            holder.openSecondaryPane(page.workingDirectory ?? "", arrangement: general.shellPaneArrangementOption)
        }
    }
}
