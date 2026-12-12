// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

@MainActor
struct DetailsLayoutColumnOrder {
    static let `default` = DetailsLayoutColumnOrder(savedOrder: [], propertyColumnIds: [])

    let ids: [String]
    private let indices: [String: Int]

    init(savedOrder: [String], propertyColumnIds: [String]) {
        var seen = Set<String>()
        var ids = savedOrder.filter {
            !Self.isPinned($0) && (DetailsLayoutColumnDefinitions.isBuiltIn($0) || propertyColumnIds.contains($0))
                && seen.insert($0).inserted
        }
        let movable = DetailsLayoutColumnIds.builtIn.filter { !Self.isPinned($0) }
        for (index, id) in movable.enumerated() where seen.insert(id).inserted {
            ids.insert(id, at: min(index, ids.count))
        }
        for id in propertyColumnIds where !Self.isPinned(id) && seen.insert(id).inserted {
            ids.append(id)
        }
        ids.insert(DetailsLayoutColumnIds.icon, at: 0)
        self.ids = ids
        indices = Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, $0) })
    }

    static func isRequired(_ id: String?) -> Bool { isPinned(id) || id == DetailsLayoutColumnIds.name }
    static func isPinned(_ id: String?) -> Bool { id == DetailsLayoutColumnIds.icon }
    func indexOf(_ id: String?) -> Int { id.flatMap { indices[$0] } ?? -1 }

    func getPrimaryId(isVisible: (String) -> Bool) -> String? {
        ids.first { !Self.isPinned($0) && isVisible($0) }
    }
}
