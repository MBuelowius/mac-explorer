import Foundation

public struct FavoriteLocations: Sendable {
    public private(set) var urls: [URL]
    public init(_ urls: [URL]) { self.urls = urls.map(\.standardizedFileURL) }

    public mutating func insert(_ folders: [URL], before target: URL? = nil) {
        var inserted: [URL] = []
        for folder in folders.map(\.standardizedFileURL) where !inserted.contains(folder) { inserted.append(folder) }
        guard !inserted.isEmpty, target.map({ !inserted.contains($0.standardizedFileURL) }) ?? true else { return }
        urls.removeAll { inserted.contains($0) }
        let index = target.flatMap { urls.firstIndex(of: $0.standardizedFileURL) } ?? urls.count
        urls.insert(contentsOf: inserted, at: index)
    }
}
