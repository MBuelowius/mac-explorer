// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

public enum LogPathHelper {
    // macOS: drive and UNC paths in diagnostic messages -> redact POSIX absolute paths as well.
    private static let absolutePath = try! NSRegularExpression(
        pattern: #"(?<![A-Za-z0-9_:/])(?:[A-Za-z]:\\|\\\\[^\\/:*?"'<>|\s]+[\\/]|/(?!/))[^:*?,"'<>|\r\n]+"#
    )
    private static let profileSegment = #"(?i)(?<=[\\/]users[\\/])[^\\/:*?"'<>|\r\n]+"#
    private static let email = #"[A-Za-z0-9._+\-]+(?:@|%40)[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#
    private static let authority = #"(?<=://)[^/?#\s"'<>|\\,;)\]]+"#

    public static func redactPath(_ path: String?) -> String {
        guard let path, !path.isEmpty else { return "[Empty]" }
        let lastSeparator = path.lastIndex { $0 == "/" || $0 == "\\" }
        return path.replacing(#/[^\\/]+/#) { match in
            let segment = String(match.output)
            if match.range.lowerBound == path.startIndex, segment.count == 2, segment.last == ":" {
                return segment
            }
            let isLastSegment = lastSeparator.map { match.range.lowerBound > $0 } ?? true
            let ext = isLastSegment ? (segment as NSString).pathExtension : ""
            return ext.isEmpty ? "%Private%" : "%Private%.\(ext)"
        }
    }

    public static func sanitizeMessage(_ message: String?) -> String {
        guard let message, !message.isEmpty else { return "" }
        let lines = message.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let scrubbed = String(line)
                .replacingOccurrences(of: email, with: "%Email%", options: .regularExpression)
                .replacingOccurrences(of: authority, with: "%Host%", options: .regularExpression)
            if scrubbed.trimmingCharacters(in: .whitespaces).hasPrefix("at ") { return scrubbed }
            let result = NSMutableString(string: scrubbed)
            for match in absolutePath.matches(in: scrubbed, range: NSRange(scrubbed.startIndex..., in: scrubbed)).reversed() {
                let token = result.substring(with: match.range)
                if token.contains("%UserName%") { continue }
                var path = token
                while let last = path.last, " .,;)]".contains(last) { path.removeLast() }
                result.replaceCharacters(in: match.range, with: redactPath(path) + token.dropFirst(path.count))
            }
            return String(result)
        }
        return redactUserName(lines.joined(separator: "\n")) ?? ""
    }

    public static func redactUserName(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return text }
        let userName = NSRegularExpression.escapedPattern(for: NSUserName())
        let scrubbed = text.replacingOccurrences(of: profileSegment, with: "%UserName%", options: .regularExpression)
        return scrubbed.replacingOccurrences(
            of: #"(?i)(?<=[\\/])"# + userName + #"(?=[\\/'"\s]|$)"#,
            with: "%UserName%",
            options: .regularExpression
        )
    }
}
