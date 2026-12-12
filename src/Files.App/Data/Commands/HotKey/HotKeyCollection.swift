// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

struct HotKeyCollection: Sequence, Equatable, CustomStringConvertible {
    static let empty = HotKeyCollection()

    private let hotKeys: [HotKey]

    init(_ hotKeys: HotKey...) { self.init(hotKeys) }

    init(_ hotKeys: some Sequence<HotKey>) {
        var bindings: [HotKey] = []
        var indices: [HotKey: Int] = [:]
        for hotKey in hotKeys where !hotKey.isNone && !hotKey.modifier.contains(.win) {
            var identity = hotKey
            identity.isVisible = true
            if let index = indices[identity] {
                if hotKey.isVisible { bindings[index] = hotKey }
            } else {
                indices[identity] = bindings.count
                bindings.append(hotKey)
            }
        }
        self.hotKeys = bindings
    }

    subscript(index: Int) -> HotKey { hotKeys.indices.contains(index) ? hotKeys[index] : .none }
    var isEmpty: Bool { hotKeys.isEmpty }
    var length: Int { hotKeys.count }
    var rawLabel: String { hotKeys.map(\.rawLabel).joined(separator: " ") }
    var localizedLabel: String { hotKeys.filter(\.isVisible).map(\.localizedLabel).joined(separator: ",  ") }
    var description: String { localizedLabel }

    static func parse(_ code: String, localized: Bool = true) -> Self {
        if localized, code.contains(",  ") {
            return Self(code.components(separatedBy: ",  ").map { HotKey.parse($0) })
        }
        if localized, HotKey.parse(code).key != .none { return HotKey.parse(code).asCollection() }
        return Self(code.split(whereSeparator: \.isWhitespace).map { HotKey.parse(String($0), localized: localized) })
    }

    func contains(_ hotKey: HotKey) -> Bool { hotKeys.contains(hotKey) }
    func makeIterator() -> IndexingIterator<[HotKey]> { hotKeys.makeIterator() }
}
