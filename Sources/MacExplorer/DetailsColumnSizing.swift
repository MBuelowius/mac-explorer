import AppKit
import CoreFoundation
import ExplorerCore

enum DetailsSizingColumn: String, CaseIterable {
    case name, modified, created, kind, size, tags, git, path, gitAuthorDetails, gitDateDetails, gitMessageDetails, gitSHADetails

    static let defaultsKey = "defaultDetailsColumnWidths"

    // Files' pinned model supplies the maxima; native composite cells retain their defaults/minima.
    var minimum: CGFloat { self == .name ? 150 : 70 }
    var maximum: CGFloat { self == .path ? 500 : (self == .name ? 1000 : 800) }
    var defaultWidth: CGFloat {
        switch self {
        case .name: 250
        case .modified, .created: 140
        case .kind, .git: 110
        case .size: 70
        case .tags: 100
        case .path, .gitAuthorDetails, .gitDateDetails, .gitMessageDetails, .gitSHADetails: 200
        }
    }

    func validated(_ width: CGFloat) -> CGFloat? {
        guard width.isFinite, width > 0 else { return nil }
        return min(maximum, max(minimum, width))
    }

    static var defaults: [String: CGFloat] {
        Dictionary(uniqueKeysWithValues: allCases.map { ($0.rawValue, $0.defaultWidth) })
    }

    static func decode(_ values: [String: Any]) -> [String: CGFloat] {
        values.reduce(into: [:]) { widths, pair in
            guard let id = Self(rawValue: pair.key), let number = pair.value as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID(),
                  let width = id.validated(CGFloat(number.doubleValue)) else { return }
            widths[pair.key] = width
        }
    }

    static func validated(_ values: [String: CGFloat]) -> [String: CGFloat] {
        values.reduce(into: [:]) { widths, pair in
            if let id = Self(rawValue: pair.key), let width = id.validated(pair.value) {
                widths[pair.key] = width
            }
        }
    }
}

@MainActor
struct DetailsWidthEditContext {
    let isCurrent: () -> Bool
    let save: ([String: CGFloat]) -> Void
}

@MainActor
struct DetailsCellPresentation {
    let font: NSFont
    let hidesExtensions: Bool
    let dateFormatter: DateLabelSnapshot
    let gitStatuses: [String: GitItemStatus]
    var gitCommits: [Data: [DetailsColumn: String]] = [:]
    let iconSize: CGFloat
    let rowHeight: CGFloat

    func text(_ entry: FileEntry, column: DetailsSizingColumn) -> String {
        switch column {
        case .name: return entry.displayName(hidingExtension: hidesExtensions)
        case .path: return entry.url.path
        case .modified: return dateFormatter.string(from: entry.modified)
        case .created: return dateFormatter.string(from: entry.created)
        case .kind: return entry.kind
        case .tags: return entry.tags.map(\.name).joined(separator: ", ")
        case .gitAuthorDetails, .gitDateDetails, .gitMessageDetails, .gitSHADetails:
            return gitCommits[GitCommitDetails.key(entry.url)]?[DetailsColumn(rawValue: column.rawValue)!] ?? ""
        case .git:
            if let status = gitStatuses[entry.url.path], case .summary = status.kind { return status.title }
            return ""
        case .size: return entry.isDirectory ? "—" : ByteCountFormatter.string(fromByteCount: entry.size, countStyle: .file)
        }
    }

    static let gitGlyphSize: CGFloat = 16

    func width(_ entry: FileEntry, column: DetailsSizingColumn) -> CGFloat {
        if column == .tags {
            return DetailsTagLayout(tags: entry.tags, font: font, rowHeight: rowHeight).width
        }
        if column == .git, let status = gitStatuses[entry.url.path] {
            switch status.kind {
            case .clean: return 16
            case .summary: break
            default: return Self.gitGlyphSize + 16
            }
        }
        return width(of: text(entry, column: column), column: column)
    }

    func width(of text: String, column: DetailsSizingColumn) -> CGFloat {
        let textWidth = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        return textWidth + (column == .name ? min(iconSize * 0.5, rowHeight - 4) + 24 : 16)
    }
}

@MainActor
enum DetailsColumnFit {
    // Native text and glyph geometry replace upstream's realized-cell character estimate.
    static func measure(rowCount: Int, columns: [DetailsSizingColumn], headers: [String: CGFloat],
                        isCurrent: () -> Bool,
                        width: (Int, DetailsSizingColumn) -> CGFloat,
                        yield: @MainActor () async -> Void = { await Task.yield() }) async -> [String: CGFloat]? {
        guard rowCount > 0, isCurrent(), !Task.isCancelled else { return nil }
        let columns = DetailsSizingColumn.allCases.filter { columns.contains($0) }
        var maxima = Dictionary(uniqueKeysWithValues: columns.map {
            ($0.rawValue, $0.validated(headers[$0.rawValue] ?? $0.minimum) ?? $0.minimum)
        })
        var measurements = 0
        for row in 0..<rowCount {
            guard isCurrent(), !Task.isCancelled else { return nil }
            for column in columns where maxima[column.rawValue, default: 0] < column.maximum {
                let measured = column.validated(width(row, column)) ?? column.minimum
                maxima[column.rawValue] = max(maxima[column.rawValue, default: column.minimum], measured)
                measurements += 1
                if measurements == 128 {
                    await yield()
                    guard isCurrent(), !Task.isCancelled else { return nil }
                    measurements = 0
                }
            }
            if columns.allSatisfy({ maxima[$0.rawValue] == $0.maximum }) { break }
        }
        return isCurrent() && !Task.isCancelled ? maxima : nil
    }
}
