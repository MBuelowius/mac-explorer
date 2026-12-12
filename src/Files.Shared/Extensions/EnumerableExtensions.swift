// Copyright (c) Files Community
// Licensed under the MIT License.

public enum EnumerableExtensions {
    public static func createEnumerable<Element>(_ item: Element) -> some Sequence<Element> {
        CollectionOfOne(item)
    }

    public static func createList<Element>(_ item: Element) -> [Element] {
        [item]
    }
}

public extension Array where Element: Equatable {
    @discardableResult
    mutating func addIfNotPresent(_ element: Element) -> Self {
        if !contains(element) { append(element) }
        return self
    }
}

public extension Sequence where Element: Sendable {
    // macOS: .NET Dataflow blocks and TaskScheduler -> Swift structured task groups.
    func parallelForEachAsync(
        maxDegreeOfParallelism: Int? = nil,
        _ body: @escaping @Sendable (Element) async throws -> Void
    ) async throws {
        if let maxDegreeOfParallelism { precondition(maxDegreeOfParallelism > 0) }
        try await withThrowingTaskGroup(of: Void.self) { group in
            var active = 0
            for element in self {
                try Task.checkCancellation()
                if active == maxDegreeOfParallelism {
                    try await group.next()
                    active -= 1
                }
                group.addTask { try await body(element) }
                active += 1
            }
            try await group.waitForAll()
        }
    }

    func toListAsync() async -> [Element] {
        Array(self)
    }
}
