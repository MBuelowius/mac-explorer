// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

final class ReleaseNotesPage: NSView {
    private let viewModel = ReleaseNotesViewModel()
    private let textView = NSTextView()

    init(_ arguments: BaseShellPage.NavigationArguments) {
        super.init(frame: .zero)
        textView.isEditable = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 24, height: 20)
        textView.autoresizingMask = .width
        let scroll = NSScrollView()
        scroll.documentView = textView
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        let link = NSButton(title: "MacOS.ReleaseNotesOpenOnGitHub".getLocalizedResource(), target: self, action: #selector(openOnGitHub))
        link.bezelStyle = .inline
        let stack = NSStackView(views: [scroll, link])
        stack.orientation = .vertical
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 12, right: 0)
        fill(with: stack)
        scroll.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        show("MacOS.ReleaseNotesLoading".getLocalizedResource())
        Task { await load() }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func load() async {
        guard let releases = try? await viewModel.loadReleasesAsync() else {
            show("MacOS.ReleaseNotesUnavailable".getLocalizedResource())
            return
        }
        guard !releases.isEmpty else {
            show("MacOS.ReleaseNotesNone".getLocalizedResource())
            return
        }
        let text = NSMutableAttributedString()
        for release in releases {
            text.append(NSAttributedString(string: (release.name ?? release.tagName) + "\n",
                                           attributes: [.font: NSFont.preferredFont(forTextStyle: .title2), .foregroundColor: NSColor.labelColor]))
            let body = (try? NSAttributedString(AttributedString(
                markdown: release.body ?? "", options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))))
                ?? NSAttributedString(string: release.body ?? "")
            let styledBody = NSMutableAttributedString(attributedString: body)
            styledBody.addAttributes([.font: NSFont.preferredFont(forTextStyle: .body), .foregroundColor: NSColor.labelColor],
                                     range: NSRange(location: 0, length: styledBody.length))
            text.append(styledBody)
            text.append(NSAttributedString(string: "\n\n"))
        }
        textView.textStorage?.setAttributedString(text)
    }

    private func show(_ message: String) {
        textView.textStorage?.setAttributedString(NSAttributedString(string: message, attributes: [
            .font: NSFont.preferredFont(forTextStyle: .body), .foregroundColor: NSColor.secondaryLabelColor
        ]))
    }

    @objc private func openOnGitHub() {
        NSWorkspace.shared.open(viewModel.blogPostUrl)
    }
}
