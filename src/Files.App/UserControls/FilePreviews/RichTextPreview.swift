// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class RichTextPreview: NSView {
    let viewModel: RichTextPreviewViewModel

    init(_ viewModel: RichTextPreviewViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        let (scrollView, textView) = TextPreview.makeTextView()
        // Documents without colours keep black text; mapping them keeps it readable on the dark appearance.
        textView.usesAdaptiveColorMappingForDarkAppearance = true
        textView.textStorage?.setAttributedString(viewModel.stream ?? NSAttributedString())
        fill(with: scrollView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }
}
