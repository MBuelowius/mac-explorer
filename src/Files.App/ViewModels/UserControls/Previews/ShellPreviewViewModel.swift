// Copyright (c) Files Community
// Licensed under the MIT License.

import UniformTypeIdentifiers

// macOS: Windows preview handlers hosted over COM -> Quick Look, which renders every type an installed app declares.
final class ShellPreviewViewModel: BasePreviewModel {
    // A dynamic type means no app declared the extension, so Quick Look has nothing but an icon to show; the text
    // fallback gets the item instead, as it does on Windows when no handler is registered.
    nonisolated static func findPreviewHandlerFor(_ extension: String) -> Bool {
        guard let type = UTType(filenameExtension: String(`extension`.drop(while: { $0 == "." }))) else { return false }
        return !type.isDynamic
    }

    override func loadPreviewAndDetailsAsync() async throws -> [FileProperty] { [] }
}
