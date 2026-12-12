// Copyright (c) Files Community
// Licensed under the MIT License.

public enum LinqExtensions {
    public static func isEmpty<Elements: Sequence>(_ enumerable: Elements?) -> Bool {
        guard var iterator = enumerable?.makeIterator() else { return true }
        return iterator.next() == nil
    }
}

public extension Dictionary {
    mutating func get<Output>(_ key: Key, defaultValue: Output? = nil) -> Output? {
        guard let value = self[key] else {
            if let stored = defaultValue as? Value { self[key] = stored }
            return defaultValue
        }
        // Upstream uses the supplied default when a stored value has another type.
        return value as? Output ?? defaultValue
    }

    mutating func getAsync<Output: Sendable>(
        _ key: Key,
        defaultValue: () -> Task<Output?, Never>
    ) -> Task<Output?, Never> where Value == Task<Output?, Never> {
        if let task = self[key] { return task }
        let task = defaultValue()
        self[key] = task
        return task
    }
}

public extension Sequence {
    func whereAsync(_ predicate: @escaping @Sendable (Element) async -> Bool) async -> [Element]
    where Element: Sendable {
        await withTaskGroup(of: (Int, Element?).self) { group in
            for (index, element) in enumerated() {
                group.addTask { (index, await predicate(element) ? element : nil) }
            }
            var matches: [(Int, Element)] = []
            for await (index, element) in group {
                if let element { matches.append((index, element)) }
            }
            return matches.sorted { $0.0 < $1.0 }.map { $0.1 }
        }
    }

    func exceptBy<Key: Hashable>(
        _ other: some Sequence<Element>,
        keySelector: (Element) -> Key
    ) -> [Element] {
        var seen = Set(other.map(keySelector))
        return filter { seen.insert(keySelector($0)).inserted }
    }

    func intersectBy<Key: Hashable>(
        _ other: some Sequence<Element>,
        keySelector: (Element) -> Key
    ) -> [Element] {
        let keys = other.reduce(into: [Key: Int]()) { counts, element in
            counts[keySelector(element), default: 0] += 1
        }
        return flatMap { element in
            repeatElement(element, count: keys[keySelector(element)] ?? 0)
        }
    }
}

public extension Array {
    func removeFrom(_ index: Int) -> Self {
        index <= 0 ? [] : Array(prefix(index - 1))
    }
}

public extension Array where Element: Comparable {
    @discardableResult
    mutating func addSorted(_ item: Element) -> Int {
        if last.map({ $0 <= item }) ?? true {
            append(item)
            return count
        }

        var lower = startIndex
        var upper = endIndex
        while lower < upper {
            let middle = lower + (upper - lower) / 2
            if self[middle] < item {
                lower = middle + 1
            } else {
                upper = middle
            }
        }
        insert(item, at: lower)
        return lower
    }
}
