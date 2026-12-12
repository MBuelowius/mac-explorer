// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
class BaseDecompressArchiveAction: BaseUIAction {
    unowned let ioc: Ioc
    var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    init(ioc: Ioc) { self.ioc = ioc }

    var label: String { "" }
    var description: String { "" }
    var glyph: RichGlyph { .none }
    var category: ActionCategory { .archive }
    var accessKey: String { "" }
    var hotKey: HotKey { .none }
    var isAccessibleGlobally: Bool { true }
    var isExecutable: Bool {
        guard canShowDialog else { return false }
        if content.pageType == .zipFolder { return allowsOpenArchive && content.folder?.itemPath != nil }
        return ![.none, .recycleBin, .releaseNotes, .settings].contains(content.pageType)
            && content.hasSelection && content.selectedItems.allSatisfy { $0.isArchive && $0.itemPath != nil }
    }

    var allowsOpenArchive: Bool { false }
    var destination: ArchiveExtractionDestination { .choose }

    var isServiceAvailable: Bool { ioc.isServiceRegistered(IStorageArchiveService.self) }

    func executeAsync(_ parameter: Any?) async throws {
        guard let page = content.shellPage else { return }
        let paths = content.pageType == .zipFolder
            ? [content.folder?.itemPath].compactMap { $0 }
            : try content.selectedItems.map { try $0.getRequiredPath() }
        let service = try ioc.getCommandService(IStorageArchiveService.self)
        try await service.decompressAsync(paths, in: page, destination: destination)
    }
}
