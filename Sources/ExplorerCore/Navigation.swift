import Foundation

public struct NavigationHistory: Sendable {
    public enum Location: Equatable, Sendable {
        case home
        case folder(URL)
        public var url: URL? { if case .folder(let url) = self { url } else { nil } }
    }
    public private(set) var location: Location = .home
    private var previous: [Location] = []
    private var next: [Location] = []
    public var current: URL? { location.url }
    public var back: [URL] { previous.compactMap(\.url) }
    public var forward: [URL] { next.compactMap(\.url) }
    public var canGoBack: Bool { !previous.isEmpty }
    public var canGoForward: Bool { !next.isEmpty }
    public init() {}

    public mutating func visit(_ url: URL) {
        visit(.folder(url.standardizedFileURL))
    }

    public mutating func visitHome() { visit(.home) }

    private mutating func visit(_ destination: Location) {
        guard location != destination else { return }
        previous.append(location)
        location = destination
        next.removeAll()
    }

    public mutating func goBack() {
        guard let destination = previous.popLast() else { return }
        next.append(location)
        location = destination
    }

    public mutating func goForward() {
        guard let destination = next.popLast() else { return }
        previous.append(location)
        location = destination
    }

    public static func parse(_ text: String) throws -> URL {
        if text.hasPrefix("file://") {
            guard let url = URL(string: text), url.isFileURL, url.host == nil || url.host == "" || url.host == "localhost" else { throw ExplorerError.invalidAddress }
            return url.standardizedFileURL
        }
        let path = NSString(string: text).expandingTildeInPath
        guard path.hasPrefix("/") else { throw ExplorerError.invalidAddress }
        return URL(fileURLWithPath: path).standardizedFileURL
    }

    public static func ancestors(of url: URL) -> [URL] {
        var location = url.standardizedFileURL
        var ancestors = [location]
        while location.path != "/" {
            location = location.deletingLastPathComponent()
            ancestors.append(location)
        }
        return ancestors.reversed()
    }
}

public struct SavedTab: Codable, Sendable {
    public var path: String?
    public var options: BrowseOptions
    public var icons: Bool
    public var group: UUID?
    public init(path: String?, options: BrowseOptions, icons: Bool, group: UUID? = nil) {
        self.path = path
        self.options = options
        self.icons = icons
        self.group = group
    }
}
