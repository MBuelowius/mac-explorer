// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

@MainActor
struct StorageTests {
    @Test func enumeratesFilesFoldersAndHiddenEntries() async throws {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appending(component: UUID().uuidString)
        try manager.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: root) }

        for name in ["notes.txt", "photo.jpg", ".hidden"] {
            try Data().write(to: root.appending(component: name))
        }
        try manager.createDirectory(at: root.appending(component: "Subfolder"), withIntermediateDirectories: false)

        let items = try await MacOSStorageEnumerator.listEntries(root.path)
        let byName = Dictionary(uniqueKeysWithValues: items.compactMap { item in item.name.map { ($0, item) } })
        #expect(Set(byName.keys) == ["notes.txt", "photo.jpg", ".hidden", "Subfolder"])
        #expect(byName["notes.txt"]?.primaryItemAttribute == .file)
        #expect(byName["photo.jpg"]?.primaryItemAttribute == .file)
        #expect(byName[".hidden"]?.primaryItemAttribute == .file)
        #expect(byName["Subfolder"]?.primaryItemAttribute == .folder)
        #expect(items.filter(\.isHiddenItem).map(\.name) == [".hidden"])
    }

    @Test func rootDriveReportsNameAndCapacity() async throws {
        let item = try await DriveItem.createFromPropertiesAsync(URL(fileURLWithPath: "/", isDirectory: true))
        #expect(!item.name.isEmpty)
        #expect(item.path == "/")
        #expect(item.maxSpace > 0)
    }
}
