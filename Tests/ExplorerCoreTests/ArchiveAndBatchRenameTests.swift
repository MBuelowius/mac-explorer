import Foundation
import Testing
@testable import ExplorerCore

@Test func zipRoundTripAndUniquePublicationUndo() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("report $(literal); café.txt", contents: "Archive content")
    let staging = fixture.root.appendingPathComponent("staging")
    let extracted = fixture.root.appendingPathComponent("extracted")
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
    try FileManager.default.createDirectory(at: extracted, withIntermediateDirectories: false)
    let archive = try ArchiveOperations.compress([source], in: staging)
    let folder = try ArchiveOperations.extract(archive, in: extracted)
    #expect(try String(contentsOf: folder.appendingPathComponent(source.lastPathComponent), encoding: .utf8) == "Archive content")
    let existing = try fixture.file(archive.lastPathComponent, contents: "Do not overwrite")
    let operations = try fixture.operations()
    let result = try await operations.transfer([archive], to: fixture.root, mode: .copy, collision: { _, _ in .keepBoth }, progress: { _ in })
    #expect(result.record.completed == 1)
    #expect(result.record.items[0].destination != existing)
    #expect(try String(contentsOf: existing, encoding: .utf8) == "Do not overwrite")
    try await operations.undo(result.undo)
    #expect(!FileManager.default.fileExists(atPath: result.record.items[0].destination!.path))
}

@Test func zipRejectsTraversalLinksAndCorruptHeaders() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("safe.txt")
    let staging = fixture.root.appendingPathComponent("staging")
    try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
    let archive = try ArchiveOperations.compress([source], in: staging)
    let original = try Data(contentsOf: archive)
    var traversal = original
    let safe = Data("safe.txt".utf8)
    let unsafe = Data("../x.txt".utf8)
    while let range = traversal.range(of: safe) { traversal.replaceSubrange(range, with: unsafe) }
    #expect(throws: (any Error).self) { try ArchiveOperations.validateZIP(traversal) }
    var link = original
    let central = try #require(link.range(of: Data([0x50, 0x4b, 0x01, 0x02]))?.lowerBound)
    link[central + 40] = 0xff
    link[central + 41] = 0xa1
    #expect(throws: (any Error).self) { try ArchiveOperations.validateZIP(link) }
    #expect(throws: (any Error).self) { try ArchiveOperations.validateZIP(Data(original.prefix(20))) }
}

@Test func batchRenamePreviewPreservesExtensionsAndUndo() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let first = try fixture.file("draft.one.txt", contents: "one")
    let second = try fixture.file("draft.two.txt", contents: "two")
    let changes = try BatchRename.preview([first, second], find: "draft", replacement: "final", prefix: "2026-", suffix: "-done")
    #expect(changes.map(\.name) == ["2026-final.one-done.txt", "2026-final.two-done.txt"])
    let operations = try fixture.operations()
    let result = try await BatchRename.perform(changes, operations: operations, progress: { _ in })
    #expect(result.record.completed == 2)
    try await operations.undo(result.undo)
    #expect(try String(contentsOf: first, encoding: .utf8) == "one")
    #expect(try String(contentsOf: second, encoding: .utf8) == "two")
}

@Test func batchRenameRejectsCollisionsBeforeChangingFiles() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let first = try fixture.file("draft.txt", contents: "original")
    _ = try fixture.file("final.txt", contents: "existing")
    #expect(throws: (any Error).self) { try BatchRename.preview([first], find: "draft", replacement: "final", prefix: "", suffix: "") }
    #expect(throws: (any Error).self) { try BatchRename.preview([first], find: "", replacement: "", prefix: "../", suffix: "") }
    #expect(try String(contentsOf: first, encoding: .utf8) == "original")
}

@Test func zipMultipleItemsIncludesHiddenFilesAndFolders() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let hidden = try fixture.file(".hidden", contents: "hidden")
    let folder = fixture.root.appendingPathComponent("Folder")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    try Data("nested".utf8).write(to: folder.appendingPathComponent("nested.txt"))
    let workspace = fixture.root.appendingPathComponent("workspace")
    let extraction = fixture.root.appendingPathComponent("extraction")
    try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: false)
    try FileManager.default.createDirectory(at: extraction, withIntermediateDirectories: false)
    let archive = try ArchiveOperations.compress([hidden, folder], in: workspace)
    let result = try ArchiveOperations.extract(archive, in: extraction)
    #expect(try String(contentsOf: result.appendingPathComponent(".hidden"), encoding: .utf8) == "hidden")
    #expect(try String(contentsOf: result.appendingPathComponent("Folder/nested.txt"), encoding: .utf8) == "nested")
}

@Test func batchRenamePartialFailureKeepsUndoForCompletedItems() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let first = try fixture.file("first.txt", contents: "first")
    let missing = try fixture.file("missing.txt")
    let changes = try BatchRename.preview([first, missing], find: "", replacement: "", prefix: "new-", suffix: "")
    try FileManager.default.removeItem(at: missing)
    let operations = try fixture.operations()
    let result = try await BatchRename.perform(changes, operations: operations, progress: { _ in })
    #expect(result.record.completed == 1)
    #expect(result.record.failed == 1)
    #expect(result.undo.count == 1)
    try await operations.undo(result.undo)
    #expect(try String(contentsOf: first, encoding: .utf8) == "first")
}
