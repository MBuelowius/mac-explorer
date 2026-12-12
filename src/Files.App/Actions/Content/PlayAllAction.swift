// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import UniformTypeIdentifiers

struct PlayAllAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { (content.selectedItems.count > 1 ? "PlayAll" : "Play").getLocalizedResource() }

    var description: String { "PlayAllDescription".getLocalizedResource() }

    var category: ActionCategory { .media }

    var glyph: RichGlyph { RichGlyph("\u{E768}") }

    var isExecutable: Bool {
        content.pageType != .recycleBin && content.hasSelection
            && content.selectedItems.allSatisfy { item in
                guard let suffix = item.itemPath.map({ URL(fileURLWithPath: $0).pathExtension }),
                      let type = UTType(filenameExtension: suffix) else { return false }
                return type.conforms(to: .audiovisualContent)
            }
    }

    // macOS: Windows media extension checks and Launcher -> UniformTypeIdentifiers and NSWorkspace.
    func executeAsync(_ parameter: Any?) async throws {
        for item in content.selectedItems {
            try OpenItemAction.openFile(item.getRequiredPath())
        }
    }
}
