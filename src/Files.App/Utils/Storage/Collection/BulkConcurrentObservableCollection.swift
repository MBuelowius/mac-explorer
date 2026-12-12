// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Observation

// macOS: WinUI's synchronized observable list -> main-actor storage with Observation and Combine change events.
@MainActor
@Observable
class BulkConcurrentObservableCollection<Element> {
    private(set) var items: [Element]
    var isSorted = false
    var count: Int { items.count }
    @ObservationIgnored let collectionChanged = PassthroughSubject<Void, Never>()
    @ObservationIgnored private var bulkDepth = 0
    @ObservationIgnored private var hasPendingChanges = false

    init(_ items: [Element] = []) { self.items = items }

    subscript(index: Int) -> Element {
        get { items[index] }
        set {
            items[index] = newValue
            didChange()
        }
    }

    func beginBulkOperation() { bulkDepth += 1 }

    func endBulkOperation() {
        guard bulkDepth > 0 else { return }
        bulkDepth -= 1
        if bulkDepth == 0 && hasPendingChanges {
            hasPendingChanges = false
            collectionChanged.send()
        }
    }

    func add(_ item: Element) {
        items.append(item)
        didChange()
    }

    func addRange(_ elements: [Element]) {
        guard !elements.isEmpty else { return }
        items.append(contentsOf: elements)
        didChange()
    }

    func insert(_ item: Element, at index: Int) {
        items.insert(item, at: index)
        didChange()
    }

    func removeAt(_ index: Int) {
        items.remove(at: index)
        didChange()
    }

    func move(_ oldIndex: Int, to newIndex: Int) {
        guard oldIndex != newIndex else { return }
        let item = items.remove(at: oldIndex)
        items.insert(item, at: newIndex)
        didChange()
    }

    func replaceAll(_ elements: [Element]) {
        items = elements
        didChange()
    }

    func clear() {
        guard !items.isEmpty else { return }
        replaceAll([])
    }

    func sort(by order: (Element, Element) -> Bool) {
        items.sort(by: order)
        didChange(isSorted: true)
    }

    private func didChange(isSorted: Bool = false) {
        self.isSorted = isSorted
        itemsDidChange()
        if bulkDepth == 0 { collectionChanged.send() }
        else { hasPendingChanges = true }
    }

    func itemsDidChange() {}
}
