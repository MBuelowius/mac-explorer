// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Observation

@MainActor
@Observable
final class GroupableBulkConcurrentObservableCollection<Element>: BulkConcurrentObservableCollection<Element> {
    private(set) var groupedCollection: [GroupedCollection<Element>]?
    var isGrouped: Bool { itemGroupKeySelector != nil }
    var itemGroupKeySelector: ((Element) -> String?)? {
        didSet { resetGroups() }
    }
    var getGroupHeaderInfo: ((GroupedCollection<Element>) -> Void)?
    var getExtendedGroupHeaderInfo: ((GroupedCollection<Element>) -> Void)?

    override func itemsDidChange() { resetGroups() }

    func resetGroups() {
        guard let itemGroupKeySelector else {
            groupedCollection = nil
            return
        }
        var keys: [String] = []
        var itemsByKey: [String: [Element]] = [:]
        for item in items {
            let key = itemGroupKeySelector(item)
            (item as? any IGroupableItem)?.key = key
            guard let key else { continue }
            if itemsByKey[key] == nil { keys.append(key) }
            itemsByKey[key, default: []].append(item)
        }

        let oldGroups = Dictionary(uniqueKeysWithValues: (groupedCollection ?? []).compactMap { group in
            group.model.key.map { ($0, group) }
        })
        groupedCollection = keys.map { key in
            if let group = oldGroups[key] {
                group.replaceAll(itemsByKey[key, default: []])
                return group
            }
            let group = GroupedCollection(key: key, items: itemsByKey[key, default: []])
            group.getExtendedGroupHeaderInfo = getExtendedGroupHeaderInfo
            getGroupHeaderInfo?(group)
            return group
        }
    }
}
