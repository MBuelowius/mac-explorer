import Foundation

public struct TabPlacement: Sendable, Equatable {
    public let id: UUID
    public var group: UUID
    public init(id: UUID, group: UUID) { self.id = id; self.group = group }
}

public struct TabArrangement: Sendable {
    public private(set) var tabs: [TabPlacement]
    public init(_ tabs: [TabPlacement]) { self.tabs = tabs }

    @discardableResult
    public mutating func move(_ id: UUID, into group: UUID, before target: UUID? = nil) -> Bool {
        guard let source = tabs.firstIndex(where: { $0.id == id }) else { return false }
        if let target {
            guard target != id, tabs.contains(where: { $0.id == target && $0.group == group }) else { return false }
        }
        var tab = tabs.remove(at: source)
        tab.group = group
        let index = target.flatMap { target in tabs.firstIndex(where: { $0.id == target }) } ??
            tabs.lastIndex(where: { $0.group == group }).map { $0 + 1 } ?? tabs.endIndex
        tabs.insert(tab, at: index)
        return true
    }
}
