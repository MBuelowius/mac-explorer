// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

final class OpenInOtherPaneFromSidebarAction: BaseOpenInOtherPaneAction {
    override var isAccessibleGlobally: Bool { false }

    override var isExecutable: Bool {
        canOpen && !paths.isEmpty && sidebar.rightClickedItem?.menuOptions?.isLocationItem == true
    }

    private var sidebar: any ISidebarContext { ioc.getRequiredService(ISidebarContext.self) }
    override var paths: [String] { [sidebar.rightClickedItem?.path].compactMap { $0 } }
}
