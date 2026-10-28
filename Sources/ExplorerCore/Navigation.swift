import Foundation

public struct NavigationHistory: Equatable, Sendable {
    public enum Direction: Equatable, Sendable {
        case back, forward
    }

    public enum Location: Equatable, Sendable {
        case home
        case folder(URL)
        public var url: URL? { if case .folder(let url) = self { url } else { nil } }
    }

    public struct Entry: Equatable, Sendable {
        public let location: Location
        public let distance: Int
    }

    public private(set) var location: Location = .home
    private var previous: [Location] = []
    private var next: [Location] = []
    public var current: URL? { location.url }
    public var back: [URL] { previous.compactMap(\.url) }
    public var forward: [URL] { next.compactMap(\.url) }
    public var canGoBack: Bool { !previous.isEmpty }
    public var canGoForward: Bool { !next.isEmpty }
    public init(initialLocation: Location = .home) {
        switch initialLocation {
        case .home: location = .home
        case .folder(let url): location = .folder(url.standardizedFileURL)
        }
    }

    public func entries(in direction: Direction) -> [Entry] {
        let stack = direction == .back ? previous : next
        return stack.reversed().enumerated().map { Entry(location: $0.element, distance: $0.offset + 1) }
    }

    public mutating func go(_ direction: Direction, distance: Int) -> Bool {
        let count = direction == .back ? previous.count : next.count
        guard distance > 0, distance <= count else { return false }
        for _ in 0..<distance {
            switch direction {
            case .back: goBack()
            case .forward: goForward()
            }
        }
        return true
    }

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
    public var companionPath: String?
    public var viewMode: String?
    public var iconGrouping: String?
    public var iconSize: Double?
    public var companionViewMode: String?
    public var companionOptions: BrowseOptions?
    public var companionIconSize: Double?
    public var companionIconGrouping: String?
    public var groupDirection: String?
    public var companionGroupDirection: String?
    public var paneVertical: Bool?
    public var windowFrame: String?
    public var isSelected: Bool?
    public var isActive: Bool?
    public var isMiniaturized: Bool?
    public init(path: String?, options: BrowseOptions, icons: Bool, group: UUID? = nil, companionPath: String? = nil, viewMode: String? = nil, iconGrouping: String? = nil, iconSize: Double? = nil, companionViewMode: String? = nil, companionOptions: BrowseOptions? = nil, companionIconSize: Double? = nil, companionIconGrouping: String? = nil, groupDirection: String? = nil, companionGroupDirection: String? = nil, paneVertical: Bool? = nil, windowFrame: String? = nil, isSelected: Bool? = nil, isActive: Bool? = nil, isMiniaturized: Bool? = nil) {
        self.path = path
        self.options = options
        self.icons = icons
        self.group = group
        self.companionPath = companionPath
        self.viewMode = viewMode
        self.iconGrouping = iconGrouping
        self.iconSize = iconSize
        self.companionViewMode = companionViewMode
        self.companionOptions = companionOptions
        self.companionIconSize = companionIconSize
        self.companionIconGrouping = companionIconGrouping
        self.groupDirection = groupDirection
        self.companionGroupDirection = companionGroupDirection
        self.paneVertical = paneVertical
        self.windowFrame = windowFrame
        self.isSelected = isSelected
        self.isActive = isActive
        self.isMiniaturized = isMiniaturized
    }
}
