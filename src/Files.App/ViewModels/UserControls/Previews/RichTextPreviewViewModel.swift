// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class RichTextPreviewViewModel: BasePreviewModel {
    // macOS: a WinRT stream for RichEditBox -> the parsed document, which NSAttributedString reads for RTF, RTFD,
    // Word (.doc, .docx) and OpenDocument text.
    private(set) var stream: NSAttributedString?

    override func loadPreviewAndDetailsAsync() async throws -> [FileProperty] {
        stream = try await Self.readDocumentAsync(try previewFile)
        return []
    }

    @concurrent
    private nonisolated static func readDocumentAsync(_ url: URL) async throws -> NSAttributedString {
        try NSAttributedString(url: url, options: [:], documentAttributes: nil)
    }
}
