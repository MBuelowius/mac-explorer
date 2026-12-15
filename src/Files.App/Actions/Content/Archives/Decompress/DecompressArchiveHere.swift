// Copyright (c) Files Community
// Licensed under the MIT License.

final class DecompressArchiveHereAction: BaseDecompressArchiveAction {
    override var label: String { "ExtractHere".getLocalizedResource() }

    override var description: String { "DecompressArchiveHereDescription".getLocalizedFormatResource(content.selectedItems.count) }

    override var accessKey: String { "H" }

    override func executeAsync(_ parameter: Any?) async throws {
        await decompressArchiveHereAsync()
    }
}
