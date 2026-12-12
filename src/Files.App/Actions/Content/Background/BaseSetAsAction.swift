// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import UniformTypeIdentifiers

@MainActor
class BaseSetAsAction: IAction {
    unowned let ioc: Ioc
    var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "" }
    var description: String { "" }
    var extendedLabel: String { label }
    var glyph: RichGlyph { .none }
    var accessKey: String { "" }
    var category: ActionCategory { .image }
    var isExecutable: Bool {
        content.shellPage != nil && ![.recycleBin, .zipFolder, .releaseNotes, .settings].contains(content.pageType)
            && content.hasSelection && content.selectedItems.allSatisfy { item in
                guard let path = item.itemPath, !item.isFolder,
                      let type = UTType(filenameExtension: URL(fileURLWithPath: path).pathExtension) else { return false }
                return type.conforms(to: .image)
            }
    }

    func executeAsync(_ parameter: Any?) async throws {}
}
