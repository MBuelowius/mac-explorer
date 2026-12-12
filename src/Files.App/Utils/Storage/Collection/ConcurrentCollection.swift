// Copyright (c) Files Community
// Licensed under the MIT License.

import Synchronization

// macOS: monitor locks and a blocking iterator -> a Swift Mutex with value snapshots.
final class ConcurrentCollection<Element: Sendable>: Sendable {
    private let items: Mutex<[Element]>

    init(_ items: [Element] = []) { self.items = Mutex(items) }

    var count: Int { items.withLock { $0.count } }

    subscript(index: Int) -> Element {
        get { items.withLock { $0[index] } }
        set { items.withLock { $0[index] = newValue } }
    }

    func add(_ item: Element) { items.withLock { $0.append(item) } }
    func addRange(_ elements: [Element]) { items.withLock { $0.append(contentsOf: elements) } }
    func clear() { items.withLock { $0.removeAll() } }
    func insert(_ item: Element, at index: Int) { items.withLock { $0.insert(item, at: index) } }
    func removeAt(_ index: Int) { _ = items.withLock { $0.remove(at: index) } }
    func toList() -> [Element] { items.withLock { $0 } }
}
