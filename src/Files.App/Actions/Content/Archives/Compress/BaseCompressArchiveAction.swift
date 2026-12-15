// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
class BaseCompressArchiveAction: BaseUIAction {
    unowned let ioc: Ioc
    var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }
    var storageArchiveService: (any IStorageArchiveService)? { ioc.getService(IStorageArchiveService.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "" }
    var description: String { "" }
    var extendedLabel: String { label }
    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Zip") }
    var category: ActionCategory { .archive }
    var isExecutable: Bool {
        isContextPageTypeAdaptedToCommand && storageArchiveService?.canCompress(content.selectedItems) == true && canShowDialog
    }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(IStorageArchiveService.self) }

    func executeAsync(_ parameter: Any?) async throws {}

    // macOS: Windows libraries and their default save folder have no counterpart; the working directory is used as is.
    func getDestination() throws -> (sources: [String], directory: String, fileName: String) {
        let sources = try content.selectedItems.map { try $0.getRequiredPath() }
        guard !sources.isEmpty, let directory = content.shellPage?.workingDirectory else { return (sources, "", "") }
        return (sources, directory, ((sources.count == 1 ? sources[0] : directory) as NSString).lastPathComponent)
    }

    private var isContextPageTypeAdaptedToCommand: Bool {
        ![.recycleBin, .zipFolder, .releaseNotes, .settings, .none].contains(content.pageType)
    }
}
