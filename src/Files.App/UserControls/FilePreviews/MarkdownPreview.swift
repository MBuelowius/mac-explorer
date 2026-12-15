// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class MarkdownPreview: NSView {
    let viewModel: MarkdownPreviewViewModel

    init(_ viewModel: MarkdownPreviewViewModel) {
        self.viewModel = viewModel
        super.init(frame: .zero)
        let (scrollView, textView) = TextPreview.makeTextView()
        textView.textStorage?.setAttributedString(Self.render(viewModel.textValue ?? ""))
        fill(with: scrollView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // macOS: the Community Toolkit MarkdownTextBlock -> Foundation's Markdown parser, with block styles applied from the
    // presentation intents the parser leaves for the renderer.
    static func render(_ markdown: String) -> NSAttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .full, failurePolicy: .returnPartiallyParsedIfPossible)
        guard let parsed = try? AttributedString(markdown: markdown, options: options) else { return NSAttributedString(string: markdown) }
        let body = NSFont.systemFont(ofSize: NSFont.systemFontSize)
        let code = NSFont.monospacedSystemFont(ofSize: NSFont.smallSystemFontSize, weight: .regular)
        let result = NSMutableAttributedString()
        var previousBlock: Int?
        for run in parsed.runs {
            let blocks = run.presentationIntent?.components ?? []
            var font = body
            var color = NSColor.labelColor
            var prefix = ""
            if let block = blocks.first?.identity, block != previousBlock {
                if let item = blocks.lazy.compactMap({ if case .listItem(let ordinal) = $0.kind { ordinal } else { nil } }).first {
                    let ordered = blocks.contains { if case .orderedList = $0.kind { true } else { false } }
                    prefix = ordered ? "\(item). " : "• "
                }
                if previousBlock != nil { result.append(NSAttributedString(string: prefix.isEmpty ? "\n\n" : "\n")) }
                previousBlock = block
            }
            for block in blocks {
                switch block.kind {
                case .header(let level): font = .systemFont(ofSize: max(body.pointSize, 24 - CGFloat(level) * 2), weight: .bold)
                case .codeBlock: font = code
                case .blockQuote: color = .secondaryLabelColor
                default: break
                }
            }
            let inline = run.inlinePresentationIntent ?? []
            if inline.contains(.code) { font = code }
            var traits: NSFontDescriptor.SymbolicTraits = []
            if inline.contains(.stronglyEmphasized) { traits.insert(.bold) }
            if inline.contains(.emphasized) { traits.insert(.italic) }
            if !traits.isEmpty {
                font = NSFont(descriptor: font.fontDescriptor.withSymbolicTraits(font.fontDescriptor.symbolicTraits.union(traits)), size: font.pointSize) ?? font
            }
            var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
            // Links in an untrusted file open only web and mail addresses, never file or app URL schemes.
            if let link = run.link, ["http", "https", "mailto"].contains(link.scheme?.lowercased()) { attributes[.link] = link }
            if inline.contains(.strikethrough) { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            result.append(NSAttributedString(string: prefix + String(parsed[run.range].characters), attributes: attributes))
        }
        return result
    }
}
