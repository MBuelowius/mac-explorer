// Copyright (c) Files Community
// Licensed under the MIT License.

import PDFKit

final class PDFPreviewViewModel: BasePreviewModel {
    // macOS: upstream renders up to Constants.PreviewPane.PDFPageLimit pages to bitmaps for a FlipView; PDFView draws
    // pages lazily, so every page is available without the memory cost the limit guards against.
    private(set) var document: PDFDocument?

    override func loadPreviewAndDetailsAsync() async throws -> [FileProperty] {
        guard let document = PDFDocument(url: try previewFile) else { throw CocoaError(.fileReadCorruptFile) }
        self.document = document
        // Add the number of pages to the details
        return [Self.getFileProperty("PropertyPageCount", Double(document.pageCount))]
    }
}
