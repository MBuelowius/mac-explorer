import Foundation

enum OmnibarInputError: LocalizedError {
    case invalidPath, emptyQuery, searchUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidPath: "Enter a folder path, local file:// URL, Home, or a mounted volume name. Use ? query to search."
        case .emptyQuery: "Enter a search query after ?."
        case .searchUnavailable: "Search is unavailable in this view."
        }
    }
}

enum OmnibarSuggestions {
    static func path(_ input: String, current: URL?, shortcuts: [(String, URL)]) throws -> String {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.contains("\0") else { throw OmnibarInputError.invalidPath }
        if let shortcut = shortcuts.first(where: { $0.0.caseInsensitiveCompare(text) == .orderedSame }) {
            return shortcut.1.path
        }
        if text.lowercased().hasPrefix("file:") {
            guard let url = URL(string: text), url.isFileURL,
                  url.host == nil || url.host == "" || url.host == "localhost",
                  url.query == nil, url.fragment == nil else { throw OmnibarInputError.invalidPath }
            return url.standardizedFileURL.path + (text.hasSuffix("/") && url.path != "/" ? "/" : "")
        }
        guard !text.contains("://") else { throw OmnibarInputError.invalidPath }
        let expanded = (text as NSString).expandingTildeInPath
        guard !expanded.hasPrefix("~") else { throw OmnibarInputError.invalidPath }
        let url = expanded.hasPrefix("/") ? URL(fileURLWithPath: expanded) :
            (current ?? FileManager.default.homeDirectoryForCurrentUser).appendingPathComponent(expanded)
        let path = url.standardizedFileURL.path
        return path + (text.hasSuffix("/") && path != "/" ? "/" : "")
    }

    static func locations(_ text: String, recent: [URL], shortcuts: [(String, URL)]) -> [String] {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen = Set<String>()
        return (recent.map { ($0.lastPathComponent, $0) } + shortcuts).compactMap { name, url in
            guard query.isEmpty || name.localizedStandardContains(query) || url.path.localizedStandardContains(query),
                  seen.insert(url.standardizedFileURL.path).inserted else { return nil }
            return url.path == "/" ? "/" : url.path + "/"
        }.prefix(20).map { $0 }
    }
}
