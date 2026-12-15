// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class TextPreview: NSView {
    let viewModel: TextPreviewViewModel

    init(_ viewModel: TextPreviewViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        let (scrollView, textView) = Self.makeTextView()
        textView.string = viewModel.textValue ?? ""
        fill(with: scrollView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // macOS: WinUI's selectable RichTextBlock in a ScrollViewer -> a read-only NSTextView in its scroll view.
    static func makeTextView(wraps: Bool = true) -> (NSScrollView, NSTextView) {
        let scrollView = NSTextView.scrollableTextView()
        let textView = scrollView.documentView as! NSTextView
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = .systemFont(ofSize: NSFont.systemFontSize)
        textView.textColor = .labelColor
        textView.textContainerInset = NSSize(width: 4, height: 4)
        scrollView.drawsBackground = false
        scrollView.autohidesScrollers = true
        if !wraps {
            textView.isHorizontallyResizable = true
            textView.textContainer?.widthTracksTextView = false
            textView.textContainer?.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            scrollView.hasHorizontalScroller = true
        }
        return (scrollView, textView)
    }
}
