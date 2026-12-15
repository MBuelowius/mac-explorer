// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation
import Testing
@testable import FilesApp

@MainActor
struct ZipStorageFolderTests {
    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    }

    private func local(_ path: String) -> URL { directory.appendingPathComponent(path) }

    private func zip(_ name: String, _ paths: [String], options: [String] = []) async throws {
        let result = try await StorageArchiveService.runToolAsync("/usr/bin/bsdtar", [
            "-c", "--format", "zip", "-f", local(name).path, "-C", directory.path
        ] + options + paths)
        try #require(result.status == 0, Comment(rawValue: result.errors))
    }

    @Test func listsImplicitFoldersAndOpensFilesInsideNestedZips() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: local("folder/nested"), withIntermediateDirectories: true)
        try Data("nested document".utf8).write(to: local("folder/nested/Résumé [1].txt"))
        try await zip("folder/inner.zip", ["folder/nested/Résumé [1].txt"])
        try await zip("outer.ZIP", ["folder/inner.zip"])
        let original = try Data(contentsOf: local("outer.ZIP"))
        let root = try #require(ShellViewModel.location(for: local("outer.ZIP").path))
        #expect(root.type == .zipFolder)
        let archive = try #require(root.archive)
        #expect(try await archive.list().map(\.name) == ["folder"])
        let inner = archive.child("folder").child("inner.zip")
        #expect(try await archive.child("folder").list().first?.isZip == true)
        #expect(try await inner.list().map(\.name) == ["folder"])
        let nested = inner.child("folder").child("nested")
        let children = try await nested.list()
        #expect(children.map(\.name) == ["Résumé [1].txt"])
        let entry = nested.child("Résumé [1].txt")
        let copy = try await entry.materialize()
        defer { copy.discard() }
        #expect(copy.url.lastPathComponent == "Résumé [1].txt")
        let temporaryDirectory = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        #expect(copy.url.resolvingSymlinksInPath().path.hasPrefix(temporaryDirectory.path + "/"))
        #expect(try String(contentsOf: copy.url, encoding: .utf8) == "nested document")
        #expect(try copy.url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true)
        #expect(try Data(contentsOf: local("outer.ZIP")) == original)
        #expect(!FileManager.default.fileExists(atPath: local("outer.ZIP/folder").path))

        let path = local("outer.ZIP/folder/inner.zip/folder/nested").path
        let child = try #require(ShellViewModel.location(for: path))
        #expect(child.archive == nested)
        var history = NavigationHistory(root)
        history.navigate(to: child)
        history.goBack()
        #expect(history.current == root)
        history.goForward()
        #expect(history.current == child)
        let item = ListedItem()
        item.itemPath = path
        item.archiveEntry = (entry, try #require(children.first))
        #expect(BaseLayoutPage.pasteboardWriter(for: item) == nil)
        await #expect(throws: CocoaError.self) { try await item.setFileTagsAsync(["Blue"]) }
    }

    @Test func corruptArchivesAndCorruptEntryDataFail() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("invalid ZIP".utf8).write(to: local("corrupt.zip"))
        try await zip("outer.zip", ["corrupt.zip"])
        let corrupt = try #require(ZipStorageFolder(path: local("corrupt.zip").path))
        let outer = try #require(ZipStorageFolder(path: local("outer.zip").path))
        await #expect(throws: CocoaError.self) { try await corrupt.list() }
        await #expect(throws: CocoaError.self) { try await outer.child("corrupt.zip").list() }

        let original = Data("plain fixture content".utf8)
        try original.write(to: local("note.txt"))
        try await zip("stored.zip", ["note.txt"], options: ["--options", "zip:compression=store"])
        var bytes = try Data(contentsOf: local("stored.zip"))
        let content = try #require(bytes.range(of: original))
        bytes[content.lowerBound] ^= 1
        try bytes.write(to: local("stored.zip"), options: .atomic)
        let archive = try #require(ZipStorageFolder(path: local("stored.zip").path))
        #expect(try await archive.list().map(\.name) == ["note.txt"])
        await #expect(throws: CocoaError.self) { try await archive.child("note.txt").materialize() }
    }

    @Test func ignoresTraversalLinksAndAmbiguousFiles() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["safe.txt", "escape.txt", "other.txt"] {
            try Data(name.utf8).write(to: local(name))
        }
        try FileManager.default.createSymbolicLink(at: local("link.txt"), withDestinationURL: local("safe.txt"))
        try await zip("unsafe.zip", ["safe.txt", "escape.txt", "other.txt", "link.txt"], options: [
            "-s", ",^escape.txt$,../escape.txt,", "-s", ",^other.txt$,safe.txt,"
        ])
        let archive = try #require(ZipStorageFolder(path: local("unsafe.zip").path))
        #expect(try await archive.list().isEmpty)
        for name in ["safe.txt", "escape.txt", "link.txt"] {
            await #expect(throws: CocoaError.self) { try await archive.child(name).materialize() }
        }
        #expect(try String(contentsOf: local("safe.txt"), encoding: .utf8) == "safe.txt")
    }

    @Test func listsEncryptedEntriesWithoutOpeningThem() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data("private".utf8).write(to: local("note.txt"))
        try await zip("encrypted.zip", ["note.txt"], options: ["--options", "zip:encryption=aes256", "--passphrase", "fixture"])
        let archive = try #require(ZipStorageFolder(path: local("encrypted.zip").path))
        #expect(try await archive.list().first?.isEncrypted == true)
        await #expect(throws: CocoaError.self) { try await archive.child("note.txt").materialize() }
    }

    @Test func emptyZipAndRealFolderNamedZipKeepTheirTypes() async throws {
        defer { try? FileManager.default.removeItem(at: directory) }
        var record = Data([0x50, 0x4b, 0x05, 0x06] + Array(repeating: 0, count: 16) + [1, 0])
        record.append(UInt8(ascii: "a"))
        try record.write(to: local("empty.zip"))
        try FileManager.default.createDirectory(at: local("folder.zip"), withIntermediateDirectories: false)
        let archive = try #require(ZipStorageFolder(path: local("empty.zip").path))
        #expect(try await archive.list().isEmpty)
        #expect(ZipStorageFolder(path: local("folder.zip").path) == nil)
    }
}
