// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class CodePreview: NSView {
    let viewModel: CodePreviewViewModel

    init(_ viewModel: CodePreviewViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        let (scrollView, textView) = TextPreview.makeTextView(wraps: false)
        // macOS: Consolas -> the system monospaced font.
        let font = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        let text = viewModel.textValue ?? ""
        if viewModel.item.fileExtension?.lowercased() == ".css" || viewModel.item.fileExtension?.lowercased() == ".scss" {
            textView.textStorage?.setAttributedString(CssPreviewRenderer.render(text, font: font))
        } else {
            // macOS: ColorCode's language-aware colouring has no Mac framework counterpart; other languages show
            // monospaced plain text (MBuelowius/refiles#20).
            textView.font = font
            textView.string = text
        }
        fill(with: scrollView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
}
