// Copyright (c) Files Community
// Licensed under the MIT License.

final class DecompressArchiveAction: BaseDecompressArchiveAction {
    override var label: String { "ExtractFiles".getLocalizedResource() }

    override var description: String { "DecompressArchiveDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override var accessKey: String { "E" }

    override var hotKey: HotKey { HotKey(.e, .ctrl) }

    override var allowsOpenArchive: Bool { true }

    override var isExecutable: Bool { super.isExecutable && (content.pageType == .zipFolder ? !content.hasSelection : content.selectedItem != nil) }
}
