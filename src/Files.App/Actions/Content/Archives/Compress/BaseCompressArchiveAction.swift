// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
class BaseCompressArchiveAction: BaseUIAction {
    unowned let ioc: Ioc
    var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "" }
    var description: String { "" }
    var extendedLabel: String { label }
    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Zip") }
    var category: ActionCategory { .archive }
    var isExecutable: Bool {
        canShowDialog && ![.none, .recycleBin, .zipFolder, .releaseNotes, .settings].contains(content.pageType)
            && content.hasSelection && content.selectedItems.allSatisfy { $0.itemPath?.hasPrefix("/") == true }
    }
    var archiveName: String {
        if let path = content.selectedItem?.itemPath {
            return URL(fileURLWithPath: path).lastPathComponent
        }
        return "Archive".getLocalizedResource()
    }
    var format: ArchiveFormats? { nil }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(IStorageArchiveService.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let directory = content.shellPage?.workingDirectory else { return }
        let destination = URL(fileURLWithPath: directory, isDirectory: true)
        let paths = try content.selectedItems.map { try $0.getRequiredPath() }
        let service = try ioc.getCommandService(IStorageArchiveService.self)
        try await service.compressAsync(paths, into: destination, name: archiveName, format: format)
    }
}
