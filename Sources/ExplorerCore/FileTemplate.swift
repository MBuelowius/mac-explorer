import Foundation

public enum FileTemplate: String, CaseIterable, Sendable {
    case text = "Text Document", markdown = "Markdown Document", json = "JSON Document", csv = "CSV Document", swift = "Swift File", html = "HTML Document", empty = "Other File…"

    public var filename: String {
        switch self {
        case .text: "Untitled.txt"
        case .markdown: "Untitled.md"
        case .json: "Untitled.json"
        case .csv: "Untitled.csv"
        case .swift: "Untitled.swift"
        case .html: "Untitled.html"
        case .empty: "Untitled"
        }
    }
    public var contents: Data {
        let text: String = switch self {
        case .json: "{}\n"
        case .html: "<!doctype html>\n<html lang=\"en\">\n<head><meta charset=\"utf-8\"><title>Untitled</title></head>\n<body>\n</body>\n</html>\n"
        default: ""
        }
        return Data(text.utf8)
    }
}
