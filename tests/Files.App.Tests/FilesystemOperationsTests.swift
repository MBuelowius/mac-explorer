// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Testing
@testable import FilesApp

@MainActor
struct FilesystemOperationsTests {
    let root: String

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(component: "mx-ops-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: false)
    }

    func path(_ name: String) -> String { (root as NSString).appendingPathComponent(name) }

    func make(_ name: String, folder: Bool = false) throws {
        if folder { try FileManager.default.createDirectory(atPath: path(name), withIntermediateDirectories: true) }
        else { try Data(name.utf8).write(to: URL(fileURLWithPath: path(name))) }
    }

    func names(_ folder: String? = nil) throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: folder.map(path) ?? root))
    }

    @Test func incrementalNameKeepsBothTheWayUpstreamCountsFromTwo() throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        #expect(FilesystemOperations.getIncrementalName(path("a.txt")) == path("a.txt"))
        try make("a.txt")
        #expect(FilesystemOperations.getIncrementalName(path("a.txt")) == path("a (2).txt"))
        try make("a (2).txt")
        #expect(FilesystemOperations.getIncrementalName(path("a.txt")) == path("a (3).txt"))
        try make("Folder", folder: true)
        #expect(FilesystemOperations.getIncrementalName(path("Folder")) == path("Folder (2)"))
        try make(".gitignore")
        #expect(FilesystemOperations.getIncrementalName(path(".gitignore")) == path(".gitignore (2)"))
        try FileManager.default.createSymbolicLink(atPath: path("link"), withDestinationPath: path("missing"))
        #expect(FilesystemOperations.getIncrementalName(path("link")) == path("link (2)"))
    }

    @Test func createGeneratesUniqueNames() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        #expect(try await FilesystemOperations.createAsync(path("New folder"), .directory) == path("New folder"))
        #expect(try await FilesystemOperations.createAsync(path("New folder"), .directory) == path("New folder (2)"))
        #expect(try await FilesystemOperations.createAsync(path("New file"), .file) == path("New file"))
        #expect(try names() == ["New folder", "New folder (2)", "New file"])
    }

    @Test func copyIntoSameFolderKeepsBothAndRefusesOwnSubfolder() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        try make("a.txt")
        try make("Folder/Sub", folder: true)
        let copied = try await FilesystemOperations.copyItemsAsync([path("a.txt")], [path("a.txt")])
        #expect(copied == [path("a (2).txt")])
        #expect(try Data(contentsOf: URL(fileURLWithPath: path("a (2).txt"))) == Data("a.txt".utf8))
        await #expect(throws: (any Error).self) {
            try await FilesystemOperations.copyItemsAsync([path("Folder")], [path("Folder/Sub/Folder")])
        }
        #expect(try names("Folder/Sub").isEmpty)
    }

    @Test func moveKeepsBothOnCollisionAndSkipsSameLocation() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        try make("a.txt")
        try make("Target", folder: true)
        try make("Target/a.txt")
        let moved = try await FilesystemOperations.moveItemsAsync([path("a.txt")], [path("Target/a.txt")])
        #expect(moved == [path("Target/a (2).txt")])
        #expect(try names("Target") == ["a.txt", "a (2).txt"])
        let unchanged = try await FilesystemOperations.moveItemsAsync([path("Target/a.txt")], [path("Target/a.txt")])
        #expect(unchanged == [path("Target/a.txt")])
        #expect(try names("Target") == ["a.txt", "a (2).txt"])
    }

    @Test func renameFailsIfExistsButAllowsCaseOnlyChange() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        try make("a.txt")
        try make("b.txt")
        try await FilesystemOperations.renameAsync(path("a.txt"), "c.txt")
        await #expect(throws: (any Error).self) { try await FilesystemOperations.renameAsync(path("c.txt"), "b.txt") }
        try await FilesystemOperations.renameAsync(path("c.txt"), "C.txt")
        #expect(try names() == ["C.txt", "b.txt"])
        #expect(try Data(contentsOf: URL(fileURLWithPath: path("b.txt"))) == Data("b.txt".utf8))
    }

    @Test func deleteMovesToTrashOrRemovesPermanently() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        let settings = path("settings")
        let trash = StorageTrashBinService(directory: URL(fileURLWithPath: settings))
        let helpers = FilesystemHelpers(trash: trash)
        let name = "mx-ops-\(UUID().uuidString).txt"
        try make(name)
        try make("gone.txt")
        let trashed = trash.trashURL.appending(component: name)
        defer { do { try FileManager.default.removeItem(at: trashed) } catch { Issue.record(error) } }

        try await helpers.deleteItemsAsync([path(name)], permanently: false)
        #expect(!FileManager.default.fileExists(atPath: path(name)))
        #expect(FileManager.default.fileExists(atPath: trashed.path))
        #expect(trash.originalPath(for: trashed) == URL(fileURLWithPath: path(name)).resolvingSymlinksInPath().path)

        try await helpers.deleteItemsAsync([path("gone.txt")], permanently: true)
        #expect(!FileManager.default.fileExists(atPath: path("gone.txt")))
    }

    @Test func pasteCopiesOrMovesWhenCut() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        let pasteboard = NSPasteboard(name: .init(UUID().uuidString))
        defer { pasteboard.releaseGlobally() }
        let helpers = FilesystemHelpers(trash: StorageTrashBinService(directory: URL(fileURLWithPath: path("settings"))),
                                        pasteboard: pasteboard)
        try make("a.txt")
        try make("Target", folder: true)

        try BaseTransferItemAction.copy([path("a.txt")], to: pasteboard)
        try await helpers.performOperationTypeAsync(path("Target"))
        #expect(try names("Target") == ["a.txt"])
        #expect(FileManager.default.fileExists(atPath: path("a.txt")))

        try BaseTransferItemAction.copy([path("a.txt")], move: true, to: pasteboard)
        try await helpers.performOperationTypeAsync(path("Target"))
        #expect(try names("Target") == ["a.txt", "a (2).txt"])
        #expect(!FileManager.default.fileExists(atPath: path("a.txt")))
        #expect(pasteboard.pasteboardItems?.isEmpty != false)
    }
}
