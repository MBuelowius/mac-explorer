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

    @Test func historyUndoRedoMoveUsesResultingPathOnCollision() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        try make("source.txt")
        try make("target", folder: true)
        let destination = path("target/source.txt")
        let moved = try await FilesystemOperations.moveItemsAsync([path("source.txt")], [destination])
        try make("source.txt")
        let history = StorageHistory(.move, source: [StorageHelpers.fromPathAndType(path("source.txt"), .file)],
                                     destination: moved.map { StorageHelpers.fromPathAndType($0, .file) })
        let operations = StorageHistoryOperations(trash: StorageTrashBinService(directory: URL(fileURLWithPath: path("settings"))))
        #expect(await operations.undo(history) == .success)
        #expect(try names("target") == [])
        #expect(try names().subtracting(["settings"]) == ["source.txt", "source (2).txt", "target"])
        #expect(await operations.redo(history) == .success)
        #expect(try names("target") == ["source.txt"])
    }

    @Test func historyTrashUndoRestoresFromResultingTrashURLAndRedoUpdatesIt() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        let testRoot = FileManager.default.homeDirectoryForCurrentUser.appending(path: "mx-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: testRoot, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: testRoot) }
        let trash = StorageTrashBinService(directory: testRoot.appending(path: "settings"))
        let name = "mx-history-\(UUID().uuidString).txt"
        let original = testRoot.appending(path: name).path
        try Data(name.utf8).write(to: URL(fileURLWithPath: original))
        let trashed = try await trash.trashItemAsync(at: URL(fileURLWithPath: original))
        defer { try? FileManager.default.removeItem(at: trashed) }
        let history = StorageHistory(.recycle, source: StorageHelpers.fromPathAndType(original, .file),
                                     destination: StorageHelpers.fromPathAndType(trashed.path, .file))
        let operations = StorageHistoryOperations(trash: trash)
        #expect(await operations.undo(history) == .success)
        #expect(FileManager.default.fileExists(atPath: original))
        #expect(!FileManager.default.fileExists(atPath: trashed.path))
        #expect(await operations.redo(history) == .success)
        #expect(!FileManager.default.fileExists(atPath: original))
        #expect(history.destination?.first.map { trash.originalPath(for: URL(fileURLWithPath: $0.path)) } == original)
    }
}

@MainActor
struct ConflictResolutionTests {
    let root = FileManager.default.temporaryDirectory.appending(component: "mx-conflict-\(UUID().uuidString)").path

    func path(_ name: String) -> String { (root as NSString).appendingPathComponent(name) }

    func write(_ name: String, _ text: String) throws {
        try FileManager.default.createDirectory(atPath: (path(name) as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: path(name)))
    }

    func read(_ name: String) throws -> String { try String(contentsOfFile: path(name), encoding: .utf8) }

    @Test func temporaryArchiveTransferDoesNotEnterUndoHistory() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        try write("Staging/item.txt", "archive content")
        try FileManager.default.createDirectory(atPath: path("Target"), withIntermediateDirectories: false)
        let history = StorageHistoryWrapper()
        let helpers = FilesystemHelpers(
            trash: StorageTrashBinService(directory: URL(fileURLWithPath: path("settings"))),
            history: history, ioc: Ioc())

        let result = try await helpers.moveItemsAsync([path("Staging/item.txt")], [path("Target/item.txt")], recordHistory: false)
        #expect(result == .success)
        #expect(try read("Target/item.txt") == "archive content")
        #expect(!history.canUndo())
    }

    @Test func dialogChoicesMapToCollisionsInSourceOrder() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        try write("a.txt", "new a")
        try write("b.txt", "new b")
        try write("c.txt", "new c")
        try write("Target/a.txt", "old a")
        try write("Target/b.txt", "old b")
        let source = ["a.txt", "b.txt", "c.txt"].map(path)
        let destination = ["a.txt", "b.txt", "c.txt"].map { path("Target/\($0)") }
        let settings = GeneralSettingsService(sharingContext: UserSettingsService(directory: URL(fileURLWithPath: path("settings")), ioc: Ioc()).getSharingContext())
        let (collisions, cancel, _) = await FilesystemHelpers.getCollisions(.copy, source, destination, forceDialog: false, settings: settings) { viewModel in
            #expect(viewModel.fileSystemDialogMode.conflictsExist)
            #expect(viewModel.items.count == 3)
            let conflicts = viewModel.items.compactMap { $0 as? FileSystemDialogConflictItemViewModel }.filter(\.isConflict)
            #expect(conflicts.map(\.sourcePath) == [path("a.txt"), path("b.txt")])
            viewModel.aggregatedResolveOption = .replaceExisting
            conflicts[1].conflictResolveOption = .skip
            #expect(viewModel.aggregatedResolveOption == .none)
            return .primary
        }
        #expect(!cancel)
        #expect(collisions == [.replaceExisting, .skip, .none])

        let written = try await FilesystemOperations.copyItemsAsync(source, destination, collisions)
        #expect(written == [path("Target/a.txt"), path("Target/c.txt")])
        #expect(try read("Target/a.txt") == "new a")
        #expect(try read("Target/b.txt") == "old b")
        #expect(try FileManager.default.contentsOfDirectory(atPath: path("Target")).sorted() == ["a.txt", "b.txt", "c.txt"])
    }

    @Test func cancellingTheConflictDialogCancelsTheOperation() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        try write("a.txt", "new")
        try write("Target/a.txt", "old")
        let settings = GeneralSettingsService(sharingContext: UserSettingsService(directory: URL(fileURLWithPath: path("settings")), ioc: Ioc()).getSharingContext())
        let result = await FilesystemHelpers.getCollisions(.move, [path("a.txt")], [path("Target/a.txt")], forceDialog: false, settings: settings) { _ in .secondary }
        #expect(result.cancelOperation)
    }

    @Test func replacingAFolderMergesIntoIt() async throws {
        defer { try? FileManager.default.removeItem(atPath: root) }
        try write("Folder/new.txt", "new")
        try write("Folder/same.txt", "replacement")
        try write("Target/Folder/kept.txt", "kept")
        try write("Target/Folder/same.txt", "old")
        _ = try await FilesystemOperations.moveItemsAsync([path("Folder")], [path("Target/Folder")], [.replaceExisting])
        #expect(try FileManager.default.contentsOfDirectory(atPath: path("Target/Folder")).sorted() == ["kept.txt", "new.txt", "same.txt"])
        #expect(try read("Target/Folder/same.txt") == "replacement")
        #expect(!FileManager.default.fileExists(atPath: path("Folder")))
    }
}

struct BulkRenameTests {
    @Test func namesKeepExtensionsAndGetUniqueSuffixes() throws {
        let root = FileManager.default.temporaryDirectory.appending(component: "mx-bulk-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: root + "/Folder", withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: root) }
        for name in ["a.txt", "b.txt", "c.md", "Photo.txt"] { FileManager.default.createFile(atPath: "\(root)/\(name)", contents: nil) }
        let paths = ["b.txt", "photo.txt", "c.md", "Folder"].map { "\(root)/\($0)" }
        let names = BulkRenameDialogViewModel.getNewPaths(paths, "Photo").map { ($0 as NSString).lastPathComponent }
        #expect(names == ["Photo (2).txt", "Photo.txt", "Photo.md", "Photo"])
    }
}

@MainActor
struct ShortcutTests {
    @Test func linksResolveToTheirTargets() throws {
        let root = FileManager.default.temporaryDirectory.appending(component: "mx-link-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appending(component: "target.txt")
        FileManager.default.createFile(atPath: target.path, contents: nil)
        #expect(FilesystemOperations.createOrUpdateLink(root.appending(component: "alias").path, target.path))
        #expect(try URL(resolvingAliasFileAt: root.appending(component: "alias")).resolvingSymlinksInPath().path == target.resolvingSymlinksInPath().path)
        #expect(FilesystemOperations.createOrUpdateLink(root.appending(component: "link").path, target.path, symbolic: true))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: root.appending(component: "link").path) == target.path)
        #expect(FilesystemOperations.createOrUpdateLink(root.appending(component: "site.webloc").path, "https://example.com"))
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: root.appending(component: "site.webloc")), format: nil)
        #expect((plist as? [String: String])?["URL"] == "https://example.com")
    }

    @Test func dialogAcceptsExistingPathsAndURLs() {
        let viewModel = CreateShortcutDialogViewModel(NSTemporaryDirectory())
        viewModel.shortcutTarget = "~"
        #expect(viewModel.isShortcutValid && viewModel.destinationPathExists)
        #expect(viewModel.shortcutName == (NSHomeDirectory() as NSString).lastPathComponent)
        viewModel.shortcutTarget = "https://example.com/page"
        #expect(viewModel.isShortcutValid && !viewModel.destinationPathExists && viewModel.shortcutName == "example.com")
        viewModel.shortcutTarget = "/no/such/path"
        #expect(!viewModel.isLocationValid && viewModel.showWarningTip)
    }
}
