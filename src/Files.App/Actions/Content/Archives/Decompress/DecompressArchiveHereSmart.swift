// Copyright (c) Files Community
// Licensed under the MIT License.

final class DecompressArchiveHereSmartAction: BaseDecompressArchiveAction {
    override var label: String { "ExtractHereSmart".getLocalizedResource() }

    override var description: String { "DecompressArchiveHereSmartDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override var accessKey: String { "S" }

    override var hotKey: HotKey { HotKey(.e, .ctrlShift) }

    override var destination: ArchiveExtractionDestination { .smart }
}
