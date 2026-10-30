import Foundation

public struct ScopedTagLocation: Equatable, Sendable, Codable {
    public let tag: String
    public let roots: [URL]

    public init(tag: String, roots: [URL]) throws {
        var validation = ScopedTagResults()
        try validation.begin(tag: tag, roots: roots)
        for root in roots where root.path.contains("\0") { throw ScopedTagResults.ValidationError.invalidRoot(root) }
        self.tag = tag
        self.roots = Array(Set(roots.map { root in
            var components: [Substring] = []
            for part in root.path.split(separator: "/") {
                if part == ".." { if !components.isEmpty { components.removeLast() } }
                else if part != "." { components.append(part) }
            }
            return URL(fileURLWithPath: "/" + components.joined(separator: "/"), isDirectory: true)
        }))
            .sorted { $0.absoluteString < $1.absoluteString }
    }

    private enum CodingKeys: String, CodingKey { case tag, rootPaths }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let tag = try values.decode(String.self, forKey: .tag)
        let paths = try values.decode([String].self, forKey: .rootPaths)
        guard paths.allSatisfy({ $0.hasPrefix("/") && !$0.contains("\0") }) else {
            throw DecodingError.dataCorruptedError(forKey: .rootPaths, in: values, debugDescription: "Scope roots must be absolute local paths.")
        }
        try self.init(tag: tag, roots: paths.map { URL(fileURLWithPath: $0, isDirectory: true) })
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(tag, forKey: .tag)
        try values.encode(roots.map(\.path), forKey: .rootPaths)
    }

    public var title: String { "Tag: " + tag }
    public var scopeDescription: String { ([title] + roots.map(\.path)).joined(separator: "\n") }
}

public struct NavigationHistory: Equatable, Sendable {
    public enum Direction: Equatable, Sendable {
        case back, forward
    }

    public enum Location: Equatable, Sendable {
        case home
        case folder(URL)
        case scopedTag(ScopedTagLocation)
        public var url: URL? { if case .folder(let url) = self { url } else { nil } }
        public var scopedTag: ScopedTagLocation? { if case .scopedTag(let scope) = self { scope } else { nil } }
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
        case .scopedTag: location = initialLocation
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

    public mutating func visit(_ destination: Location) {
        let destination = destination.url.map { Location.folder($0.standardizedFileURL) } ?? destination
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
    public var scopedTag: ScopedTagLocation? = nil
    public var companionScopedTag: ScopedTagLocation? = nil
    public var companionIsHome: Bool? = nil
    public private(set) var scopedTagRestorationError: String? = nil
    public private(set) var companionScopedTagRestorationError: String? = nil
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
    public var groupDateUnit: String?
    public var companionGroupDateUnit: String?
    public var paneVertical: Bool?
    public var windowFrame: String?
    public var isSelected: Bool?
    public var isActive: Bool?
    public var isMiniaturized: Bool?
    private enum CodingKeys: String, CodingKey {
        case path, options, icons, group, companionPath, viewMode, iconGrouping, iconSize
        case companionViewMode, companionOptions, companionIconSize, companionIconGrouping
        case groupDirection, companionGroupDirection, paneVertical, windowFrame
        case groupDateUnit, companionGroupDateUnit
        case isSelected, isActive, isMiniaturized
        case scopedTag, companionScopedTag, companionIsHome
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        path = try values.decodeIfPresent(String.self, forKey: .path)
        options = try values.decode(BrowseOptions.self, forKey: .options)
        icons = try values.decode(Bool.self, forKey: .icons)
        group = try values.decodeIfPresent(UUID.self, forKey: .group)
        companionPath = try values.decodeIfPresent(String.self, forKey: .companionPath)
        companionIsHome = try? values.decodeIfPresent(Bool.self, forKey: .companionIsHome)
        do { scopedTag = try values.decodeIfPresent(ScopedTagLocation.self, forKey: .scopedTag) }
        catch { scopedTagRestorationError = "The saved tag search could not be restored. Choose Find in Folders again." }
        do { companionScopedTag = try values.decodeIfPresent(ScopedTagLocation.self, forKey: .companionScopedTag) }
        catch { companionScopedTagRestorationError = "The second pane’s saved tag search could not be restored. Choose Find in Folders again." }
        if scopedTag != nil || scopedTagRestorationError != nil { path = nil }
        if companionScopedTag != nil || companionScopedTagRestorationError != nil { companionPath = nil }
        viewMode = try values.decodeIfPresent(String.self, forKey: .viewMode)
        iconGrouping = try values.decodeIfPresent(String.self, forKey: .iconGrouping)
        iconSize = try values.decodeIfPresent(Double.self, forKey: .iconSize)
        companionViewMode = try values.decodeIfPresent(String.self, forKey: .companionViewMode)
        companionOptions = try values.decodeIfPresent(BrowseOptions.self, forKey: .companionOptions)
        companionIconSize = try values.decodeIfPresent(Double.self, forKey: .companionIconSize)
        companionIconGrouping = try values.decodeIfPresent(String.self, forKey: .companionIconGrouping)
        groupDirection = try values.decodeIfPresent(String.self, forKey: .groupDirection)
        companionGroupDirection = try values.decodeIfPresent(String.self, forKey: .companionGroupDirection)
        // New optional unit metadata must not discard an otherwise valid session.
        groupDateUnit = try? values.decodeIfPresent(String.self, forKey: .groupDateUnit)
        companionGroupDateUnit = try? values.decodeIfPresent(String.self, forKey: .companionGroupDateUnit)
        paneVertical = try values.decodeIfPresent(Bool.self, forKey: .paneVertical)
        windowFrame = try values.decodeIfPresent(String.self, forKey: .windowFrame)
        // Selection metadata must not discard otherwise valid saved tabs.
        isSelected = try? values.decodeIfPresent(Bool.self, forKey: .isSelected)
        isActive = try? values.decodeIfPresent(Bool.self, forKey: .isActive)
        isMiniaturized = try? values.decodeIfPresent(Bool.self, forKey: .isMiniaturized)
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(scopedTag == nil && scopedTagRestorationError == nil ? path : nil, forKey: .path)
        try values.encodeIfPresent(companionScopedTag == nil && companionScopedTagRestorationError == nil ? companionPath : nil, forKey: .companionPath)
        try values.encode(options, forKey: .options)
        try values.encode(icons, forKey: .icons)
        try values.encodeIfPresent(group, forKey: .group)
        try values.encodeIfPresent(viewMode, forKey: .viewMode)
        try values.encodeIfPresent(iconGrouping, forKey: .iconGrouping)
        try values.encodeIfPresent(iconSize, forKey: .iconSize)
        try values.encodeIfPresent(companionViewMode, forKey: .companionViewMode)
        try values.encodeIfPresent(companionOptions, forKey: .companionOptions)
        try values.encodeIfPresent(companionIconSize, forKey: .companionIconSize)
        try values.encodeIfPresent(companionIconGrouping, forKey: .companionIconGrouping)
        try values.encodeIfPresent(groupDirection, forKey: .groupDirection)
        try values.encodeIfPresent(companionGroupDirection, forKey: .companionGroupDirection)
        try values.encodeIfPresent(groupDateUnit, forKey: .groupDateUnit)
        try values.encodeIfPresent(companionGroupDateUnit, forKey: .companionGroupDateUnit)
        try values.encodeIfPresent(paneVertical, forKey: .paneVertical)
        try values.encodeIfPresent(windowFrame, forKey: .windowFrame)
        try values.encodeIfPresent(isSelected, forKey: .isSelected)
        try values.encodeIfPresent(isActive, forKey: .isActive)
        try values.encodeIfPresent(isMiniaturized, forKey: .isMiniaturized)
        try values.encodeIfPresent(scopedTag, forKey: .scopedTag)
        try values.encodeIfPresent(companionScopedTag, forKey: .companionScopedTag)
        if companionScopedTag == nil, companionPath == nil, companionIsHome == true {
            try values.encode(true, forKey: .companionIsHome)
        }
    }

    public init(path: String?, options: BrowseOptions, icons: Bool, group: UUID? = nil, companionPath: String? = nil, viewMode: String? = nil, iconGrouping: String? = nil, iconSize: Double? = nil, companionViewMode: String? = nil, companionOptions: BrowseOptions? = nil, companionIconSize: Double? = nil, companionIconGrouping: String? = nil, groupDirection: String? = nil, companionGroupDirection: String? = nil, paneVertical: Bool? = nil, windowFrame: String? = nil, isSelected: Bool? = nil, isActive: Bool? = nil, isMiniaturized: Bool? = nil, groupDateUnit: String? = nil, companionGroupDateUnit: String? = nil, scopedTag: ScopedTagLocation? = nil, companionScopedTag: ScopedTagLocation? = nil, companionIsHome: Bool? = nil) {
        self.scopedTag = scopedTag
        self.companionScopedTag = companionScopedTag
        self.companionIsHome = companionIsHome
        self.path = scopedTag == nil ? path : nil
        self.options = options
        self.icons = icons
        self.group = group
        self.companionPath = companionScopedTag == nil ? companionPath : nil
        self.viewMode = viewMode
        self.iconGrouping = iconGrouping
        self.iconSize = iconSize
        self.companionViewMode = companionViewMode
        self.companionOptions = companionOptions
        self.companionIconSize = companionIconSize
        self.companionIconGrouping = companionIconGrouping
        self.groupDirection = groupDirection
        self.companionGroupDirection = companionGroupDirection
        self.groupDateUnit = groupDateUnit
        self.companionGroupDateUnit = companionGroupDateUnit
        self.paneVertical = paneVertical
        self.windowFrame = windowFrame
        self.isSelected = isSelected
        self.isActive = isActive
        self.isMiniaturized = isMiniaturized
    }
}
