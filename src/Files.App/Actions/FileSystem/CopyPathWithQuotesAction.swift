// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct CopyPathWithQuotesAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "CopyPathWithQuotes".getLocalizedResource() }

    var description: String { "CopyPathWithQuotesDescription".getLocalizedResource() }

    var category: ActionCategory { .fileSystem }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.CopyAsPath") }

    var isExecutable: Bool {
        content.shellPage?.workingDirectory != nil && ![.home, .recycleBin, .releaseNotes, .settings].contains(content.pageType)
    }

    // macOS: WinUI DataPackage text -> NSPasteboard string.
    func executeAsync(_ parameter: Any?) async throws {
        let paths = [content.shellPage?.workingDirectory].compactMap { $0 }
        guard !paths.isEmpty else { return }
        let text = paths.map { "\"" + $0 + "\"" }.joined(separator: "\n")
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else { throw CocoaError(.fileWriteUnknown) }
    }
}
