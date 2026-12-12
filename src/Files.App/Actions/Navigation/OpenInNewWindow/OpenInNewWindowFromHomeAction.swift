// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

final class OpenInNewWindowFromHomeAction: BaseOpenInNewWindowAction {
    override var hotKey: HotKey { .none }

    override var isAccessibleGlobally: Bool { false }

    override var isExecutable: Bool {
        canOpen && !paths.isEmpty && (home.rightClickedItem as? WidgetFileTagCardItem)?.isFolder != false
    }

    private var home: any IHomePageContext { ioc.getRequiredService(IHomePageContext.self) }
    override var paths: [String] { [home.rightClickedItem?.path].compactMap { $0 } }
}
