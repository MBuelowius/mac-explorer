// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

enum CssPreviewRenderer {
    enum TokenKind: Equatable {
        case plain, comment, keyword, property, string
    }

    struct Run: Equatable {
        var text: String
        var kind: TokenKind
    }

    // macOS: upstream's fixed light and dark brushes -> system colours, which follow the appearance by themselves.
    static func render(_ text: String, font: NSFont) -> NSAttributedString {
        let colors: [TokenKind: NSColor] = [
            .plain: .labelColor, .comment: .systemGreen, .keyword: .systemPurple, .property: .systemBlue, .string: .systemRed
        ]
        let result = NSMutableAttributedString()
        for run in tokenize(text) {
            result.append(NSAttributedString(string: run.text, attributes: [.font: font, .foregroundColor: colors[run.kind]!]))
        }
        return result
    }

    static func tokenize(_ text: String) -> [Run] {
        var runs: [Run] = []
        func appendRun(_ text: some StringProtocol, _ kind: TokenKind) {
            guard !text.isEmpty else { return }
            if runs.last?.kind == kind { runs[runs.count - 1].text += text } else { runs.append(Run(text: String(text), kind: kind)) }
        }
        func isNameCharacter(_ character: Character) -> Bool {
            character.isLetter || character.isNumber || character == "-" || character == "_"
        }
        func commentEnd(_ line: [Character], from start: Int) -> Int? {
            guard start < line.count - 1 else { return nil }
            return (start..<line.count - 1).first { line[$0] == "*" && line[$0 + 1] == "/" }
        }

        var inComment = false
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for (lineIndex, lineText) in lines.enumerated() {
            let line = Array(lineText)
            var i = 0
            while i < line.count {
                if inComment {
                    guard let end = commentEnd(line, from: i) else {
                        appendRun(String(line[i...]), .comment)
                        i = line.count
                        break
                    }
                    appendRun(String(line[i..<end + 2]), .comment)
                    i = end + 2
                    inComment = false
                    continue
                }

                if i + 1 < line.count && line[i] == "/" && line[i + 1] == "*" {
                    guard let end = commentEnd(line, from: i + 2) else {
                        appendRun(String(line[i...]), .comment)
                        inComment = true
                        i = line.count
                        break
                    }
                    appendRun(String(line[i..<end + 2]), .comment)
                    i = end + 2
                    continue
                }

                if line[i] == "'" || line[i] == "\"" {
                    let quote = line[i]
                    let start = i
                    i += 1
                    while i < line.count {
                        if line[i] == "\\" {
                            i += 2
                            continue
                        }
                        if line[i] == quote {
                            i += 1
                            break
                        }
                        i += 1
                    }
                    appendRun(String(line[start..<min(i, line.count)]), .string)
                    continue
                }

                if line[i] == "@" {
                    let start = i
                    i += 1
                    while i < line.count && isNameCharacter(line[i]) { i += 1 }
                    appendRun(String(line[start..<i]), .keyword)
                    continue
                }

                if line[i].isLetter || line[i] == "-" || line[i] == "_" {
                    let start = i
                    i += 1
                    while i < line.count && isNameCharacter(line[i]) { i += 1 }
                    var lookahead = i
                    while lookahead < line.count && line[lookahead].isWhitespace { lookahead += 1 }
                    appendRun(String(line[start..<i]), lookahead < line.count && line[lookahead] == ":" ? .property : .plain)
                    continue
                }

                appendRun(String(line[i]), .plain)
                i += 1
            }
            if lineIndex < lines.count - 1 { appendRun("\n", .plain) }
        }
        return runs
    }
}
