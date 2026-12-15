// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

@MainActor
struct ShelfTests {
    @Test func shelfCollectsOnceAndDropsItemsDeletedElsewhere() async throws {
        let root = FileManager.default.temporaryDirectory.appending(component: "mx-shelf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appending(component: "a.txt").path, b = root.appending(component: "b.txt").path
        try Data().write(to: URL(fileURLWithPath: a))
        try Data().write(to: URL(fileURLWithPath: b))

        let shelf = ShelfViewModel()
        shelf.addItems([a, b, a, root.appending(component: "missing").path])
        #expect(shelf.items.map(\.path) == [a, b])

        try FileManager.default.removeItem(atPath: a)
        for _ in 0..<50 where shelf.items.count > 1 { try await Task.sleep(for: .milliseconds(20)) }
        #expect(shelf.items.map(\.path) == [b])

        shelf.clearItems()
        #expect(shelf.items.isEmpty)
    }

    @Test func linkDropWritesAFinderAliasToTheSource() async throws {
        let root = FileManager.default.temporaryDirectory.appending(component: "mx-shelf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(component: "a.txt")
        try Data().write(to: source)
        let alias = root.appending(component: "alias")
        try await FilesystemOperations.createLinksAsync([source.path], [alias.path])
        #expect(try URL(resolvingAliasFileAt: alias).resolvingSymlinksInPath() == source.resolvingSymlinksInPath())
    }
}
