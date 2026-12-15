// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import PDFKit

// macOS: a FlipView of rendered pages with a PipsPager -> PDFView scrolling through the pages.
final class PDFPreview: NSView {
    let viewModel: PDFPreviewViewModel

    init(_ viewModel: PDFPreviewViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        let pdfView = PDFView()
        pdfView.document = viewModel.document
        pdfView.autoScales = true
        pdfView.displayMode = .singlePageContinuous
        pdfView.backgroundColor = .clear
        fill(with: pdfView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
}
