// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

final class MarkdownPreviewViewModel: BasePreviewModel {
    private(set) var textValue: String?

    override func loadPreviewAndDetailsAsync() async throws -> [FileProperty] {
        let text = try await Self.readFileAsTextAsync(try previewFile)
        textValue = Self.escapeRawHtml(String(text.prefix(TextPreviewViewModel.textCharacterLimit)))
        return []
    }

    // Escape raw '<' outside code, so tags show as text rather than being dropped by the Markdown parser.
    nonisolated static func escapeRawHtml(_ markdown: String) -> String {
        var inFencedBlock = false
        return markdown.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let trimmed = line.drop(while: \.isWhitespace)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFencedBlock.toggle()
                return String(line)
            }
            return inFencedBlock ? String(line) : appendLineWithEscapes(line)
        }.joined(separator: "\n")
    }

    private nonisolated static func appendLineWithEscapes(_ line: Substring) -> String {
        var inInlineCode = false
        var result = ""
        for character in line {
            if character == "`" { inInlineCode.toggle() }
            result += character == "<" && !inInlineCode ? "&lt;" : String(character)
        }
        return result
    }
}
