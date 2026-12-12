// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import UniformTypeIdentifiers

@MainActor
class BaseRotateAction: IAction {
    unowned let ioc: Ioc
    var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "" }
    var description: String { "" }
    var glyph: RichGlyph { .none }
    var category: ActionCategory { .image }
    var rotation: Int { 0 }
    var isExecutable: Bool {
        content.shellPage != nil && ![.recycleBin, .zipFolder, .releaseNotes, .settings].contains(content.pageType)
            && content.hasSelection && content.selectedItems.allSatisfy { item in
                guard let path = item.itemPath,
                      let type = UTType(filenameExtension: URL(fileURLWithPath: path).pathExtension) else { return false }
                return type.conforms(to: .image)
            }
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(BitmapHelper.self) }

    func executeAsync(_ parameter: Any?) async throws {
        let paths = try content.selectedItems.map { try $0.getRequiredPath() }
        let page = content.shellPage
        let bitmap = try ioc.getCommandService(BitmapHelper.self)
        for path in paths { try await bitmap.rotateAsync(path, degrees: rotation) }
        await page?.refreshClick()
    }
}
