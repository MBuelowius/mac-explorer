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

    // The type comes from the extension, so a renamed HTML or web archive is never parsed as one.
    nonisolated static let documentTypes: [String: NSAttributedString.DocumentType] = [
        ".rtf": .rtf, ".rtfd": .rtfd, ".doc": .docFormat, ".docx": .officeOpenXML, ".odt": .openDocument
    ]

    @concurrent
    private nonisolated static func readDocumentAsync(_ url: URL) async throws -> NSAttributedString {
        guard let type = documentTypes["." + url.pathExtension.lowercased()] else { throw CocoaError(.fileReadUnsupportedScheme) }
        return try NSAttributedString(url: url, options: [.documentType: type], documentAttributes: nil)
    }
}
