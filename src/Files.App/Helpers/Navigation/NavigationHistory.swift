// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

struct NavigationHistory<Entry: Equatable> {
    private(set) var current: Entry
    private(set) var backStack: [Entry] = []
    private(set) var forwardStack: [Entry] = []

    init(_ initial: Entry) { current = initial }

    mutating func navigate(to entry: Entry) {
        guard entry != current else { return }
        backStack.append(current)
        current = entry
        forwardStack.removeAll()
    }

    mutating func goBack() {
        guard let entry = backStack.popLast() else { return }
        forwardStack.append(current)
        current = entry
    }

    mutating func goForward() {
        guard let entry = forwardStack.popLast() else { return }
        backStack.append(current)
        current = entry
    }

    mutating func removeLastPageFromBackStack() { _ = backStack.popLast() }
}
