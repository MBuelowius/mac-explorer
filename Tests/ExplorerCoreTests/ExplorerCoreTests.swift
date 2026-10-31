import Foundation
import Testing
import Darwin
@testable import ExplorerCore

struct Fixture: Sendable {
    let root: URL
    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("MacExplorerTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }
    func folder(_ name: String) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    func file(_ name: String, contents: String = "fixture content") throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(contents.utf8).write(to: url)
        return url
    }
    func cleanup() { try? FileManager.default.removeItem(at: root) }
    func operations(journal: URL? = nil) throws -> FileOperations {
        let trash = try folder("Test Trash")
        return FileOperations(journal: journal) { source in
            let destination = trash.appendingPathComponent(UUID().uuidString + "-" + source.lastPathComponent)
            try FileManager().moveItem(at: source, to: destination)
            return destination
        }
    }
}

actor Snapshots {
    var values: [DirectorySnapshot] = []
    func add(_ value: DirectorySnapshot) { values.append(value) }
    var last: [FileEntry] { values.last?.entries ?? [] }
}

@Test func acceptsOnlyLocalAbsoluteAddresses() throws {
    #expect(try NavigationHistory.parse("~/Downloads").path == NSHomeDirectory() + "/Downloads")
    #expect(try NavigationHistory.parse("file:///tmp/hello%20world").path == "/tmp/hello world")
    #expect(try NavigationHistory.parse("/tmp/a/../b").path == "/tmp/b")
    #expect(throws: ExplorerError.self) { try NavigationHistory.parse("relative/folder") }
    #expect(throws: ExplorerError.self) { try NavigationHistory.parse("file://remote/tmp") }
}

@Test func historyClearsForwardOnlyOnSuccessfulVisit() {
    var history = NavigationHistory()
    let a = URL(fileURLWithPath: "/a"), b = URL(fileURLWithPath: "/b"), c = URL(fileURLWithPath: "/c")
    history.visit(a); history.visit(b); history.goBack()
    #expect(history.current == a)
    #expect(history.forward == [b])
    var candidate = history
    candidate.goForward()
    #expect(history.current == a)
    #expect(candidate.current == b)
    history.visit(c)
    #expect(history.forward.isEmpty)
    history.visit(c)
    #expect(history.back == [a])
}

@Test func hidesHiddenFilesAndSortsFoldersFirst() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    _ = try fixture.folder("Zulu")
    _ = try fixture.file("alpha.txt")
    _ = try fixture.file(".hidden")
    let snapshots = Snapshots()
    try await DirectoryReader().read(fixture.root, options: BrowseOptions()) { await snapshots.add($0) }
    #expect(await snapshots.last.map(\.name) == ["Zulu", "alpha.txt"])
    var options = BrowseOptions(); options.showHidden = true
    try await DirectoryReader().read(fixture.root, options: options) { await snapshots.add($0) }
    #expect(await snapshots.last.count == 3)
}

@Test func recursiveSearchSkipsPackagesAndSymlinkCycles() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let child = try fixture.folder("Child")
    _ = try fixture.folder("Bundle.app")
    _ = try fixture.file("Child/match.txt")
    _ = try fixture.file("Bundle.app/match.txt")
    try FileManager.default.createSymbolicLink(at: child.appendingPathComponent("Loop"), withDestinationURL: fixture.root)
    var options = BrowseOptions(); options.query = "match"; options.recursive = true
    let snapshots = Snapshots()
    try await DirectoryReader().read(fixture.root, options: options) { await snapshots.add($0) }
    #expect(await snapshots.last.map { $0.url.resolvingSymlinksInPath().path } == [child.appendingPathComponent("match.txt").resolvingSymlinksInPath().path])
}

@Test func emitsIncrementalResultsForLargeFolders() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    for index in 0..<510 { _ = try fixture.file("item-\(index).txt") }
    let snapshots = Snapshots()
    try await DirectoryReader().read(fixture.root, options: BrowseOptions()) { await snapshots.add($0) }
    #expect(await snapshots.values.count == 3)
    #expect(await snapshots.values.first?.finished == false)
    #expect(await snapshots.last.count == 510)
}

@Test func missingAndNonDirectoryLocationsThrow() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let file = try fixture.file("file.txt")
    await #expect(throws: (any Error).self) { try await DirectoryReader().read(fixture.root.appendingPathComponent("missing"), options: BrowseOptions()) { _ in } }
    await #expect(throws: ExplorerError.self) { try await DirectoryReader().read(file, options: BrowseOptions()) { _ in } }
}

@Test func completionsContainOnlyMatchingFolders() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let folder = try fixture.folder("Projects")
    _ = try fixture.folder("Projects.app")
    _ = try fixture.file("Project.txt")
    let values = try await DirectoryReader().completions(for: fixture.root.path + "/Pro")
    #expect(values.map { $0.resolvingSymlinksInPath().path } == [folder.resolvingSymlinksInPath().path])
}

@Test func filtersKindsDatesAndNames() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let old = try fixture.file("old.txt")
    try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-40 * 86400)], ofItemAtPath: old.path)
    let image = try fixture.file("Photo.png")
    let entries = try [old, image].map { try FileEntry(url: $0) }
    var options = BrowseOptions(); options.kind = .images
    #expect(options.arrange(entries).map(\.name) == ["Photo.png"])
    options.kind = .all; options.modifiedWithinDays = 7
    #expect(options.arrange(entries).map(\.name) == ["Photo.png"])
    options.modifiedWithinDays = nil; options.query = "OLD"
    #expect(options.arrange(entries).map(\.name) == ["old.txt"])
}

@Test func createsAndUndoesEmptyFolder() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let operations = try fixture.operations()
    let action = try await operations.createFolder(in: fixture.root, name: "New Folder")
    #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("New Folder").path))
    try await operations.undo([action])
    #expect(!FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("New Folder").path))
}

@Test func refusesUndoOfFolderWithNewContents() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let operations = try fixture.operations()
    let action = try await operations.createFolder(in: fixture.root, name: "New")
    _ = try fixture.file("New/external.txt")
    await #expect(throws: ExplorerError.self) { try await operations.undo([action]) }
    #expect(FileManager.default.fileExists(atPath: fixture.root.appendingPathComponent("New/external.txt").path))
}

@Test(arguments: ["", ".", "..", "bad/name", "bad\0name"])
func rejectsInvalidNames(_ name: String) {
    #expect(throws: ExplorerError.self) { try FileOperations.validateName(name) }
}

@Test func renamePreservesUnicodeAndCanBeUndone() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let original = try fixture.file("Grüße.txt")
    let operations = try fixture.operations()
    let undo = try await operations.rename(original, to: "Résumé.txt")
    #expect(try String(contentsOf: fixture.root.appendingPathComponent("Résumé.txt"), encoding: .utf8) == "fixture content")
    try await operations.undo([undo])
    #expect(FileManager.default.fileExists(atPath: original.path))
}

@Test func renameNeverOverwritesAnotherItem() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source.txt")
    let destination = try fixture.file("destination.txt", contents: "preserve me")
    let operations = try fixture.operations()
    await #expect(throws: (any Error).self) { try await operations.rename(source, to: destination.lastPathComponent) }
    #expect(try String(contentsOf: destination, encoding: .utf8) == "preserve me")
}

@Test func supportsCaseOnlyRename() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("report.txt")
    let operations = try fixture.operations()
    let undo = try await operations.rename(source, to: "Report.txt")
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.path).contains("Report.txt"))
    try await operations.undo([undo])
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.path).contains("report.txt"))
}

@Test func undoRefusesExtendedAttributeChanges() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source.txt")
    let operations = try fixture.operations()
    let undo = try await operations.rename(source, to: "renamed.txt")
    let renamed = fixture.root.appendingPathComponent("renamed.txt")
    let bytes = Array("changed".utf8)
    #expect(bytes.withUnsafeBytes { setxattr(renamed.path, "com.macexplorer.test", $0.baseAddress, $0.count, 0, 0) } == 0)
    await #expect(throws: ExplorerError.self) { try await operations.undo([undo]) }
}

@Test func copyKeepBothPreservesBothContentsAndUndo() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source.txt")
    let destination = try fixture.folder("Destination")
    let original = try fixture.file("Destination/source.txt", contents: "existing")
    let operations = try fixture.operations()
    let result = try await operations.transfer([source], to: destination, mode: .copy, collision: { _, _ in .keepBoth }, progress: { _ in })
    #expect(result.record.completed == 1)
    #expect(try String(contentsOf: original, encoding: .utf8) == "existing")
    #expect(try String(contentsOf: destination.appendingPathComponent("source 2.txt"), encoding: .utf8) == "fixture content")
    try await operations.undo(result.undo)
    #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent("source 2.txt").path))
    #expect(FileManager.default.fileExists(atPath: source.path))
}

@Test func replacementPreservesPreviousDestinationInTrash() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source.txt", contents: "new")
    let destination = try fixture.folder("Destination")
    _ = try fixture.file("Destination/source.txt", contents: "old")
    let operations = try fixture.operations()
    let result = try await operations.transfer([source], to: destination, mode: .copy, collision: { _, _ in .replace }, progress: { _ in })
    #expect(result.record.completed == 1)
    #expect(result.undo.isEmpty)
    #expect(try String(contentsOf: destination.appendingPathComponent("source.txt"), encoding: .utf8) == "new")
    let preserved = try FileManager.default.contentsOfDirectory(at: fixture.root.appendingPathComponent("Test Trash"), includingPropertiesForKeys: nil)
    #expect(preserved.count == 1)
    #expect(try String(contentsOf: preserved[0], encoding: .utf8) == "old")
}

@Test func detectsDestinationChangesWhileCollisionChoiceIsOpen() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source.txt")
    let destination = try fixture.folder("Destination")
    let existing = try fixture.file("Destination/source.txt", contents: "old")
    let operations = try fixture.operations()
    let result = try await operations.transfer([source], to: destination, mode: .copy, collision: { _, _ in
        try! Data("external change".utf8).write(to: existing)
        return .replace
    }, progress: { _ in })
    #expect(result.record.failed == 1)
    #expect(try String(contentsOf: existing, encoding: .utf8) == "external change")
}

@Test func skipAndCancelDoNotChangeExistingFiles() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source.txt")
    let second = try fixture.file("second.txt")
    let destination = try fixture.folder("Destination")
    let existing = try fixture.file("Destination/source.txt", contents: "existing")
    let operations = try fixture.operations()
    let skipped = try await operations.transfer([source], to: destination, mode: .copy, collision: { _, _ in .skip }, progress: { _ in })
    #expect(skipped.record.items[0].outcome == .skipped)
    let cancelled = try await operations.transfer([source, second], to: destination, mode: .move, collision: { _, _ in .cancel }, progress: { _ in })
    #expect(cancelled.record.items.allSatisfy { $0.outcome == .cancelled })
    #expect(try String(contentsOf: existing, encoding: .utf8) == "existing")
    #expect(FileManager.default.fileExists(atPath: source.path))
    #expect(FileManager.default.fileExists(atPath: second.path))
}

@Test func moveAndUndoKeepTheOriginalContent() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source.txt")
    let destination = try fixture.folder("Destination")
    let operations = try fixture.operations()
    let result = try await operations.transfer([source], to: destination, mode: .move, collision: { _, _ in .skip }, progress: { _ in })
    #expect(result.record.completed == 1)
    #expect(!FileManager.default.fileExists(atPath: source.path))
    try await operations.undo(result.undo)
    #expect(try String(contentsOf: source, encoding: .utf8) == "fixture content")
}

@Test func rejectsMovingFolderIntoItself() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.folder("Source")
    let destination = try fixture.folder("Source/Child")
    let operations = try fixture.operations()
    let result = try await operations.transfer([source], to: destination, mode: .move, collision: { _, _ in .skip }, progress: { _ in })
    #expect(result.record.failed == 1)
    #expect(FileManager.default.fileExists(atPath: source.path))
}

@Test func copyPreservesSymlinksPermissionsAndExtendedAttributes() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.folder("Source")
    let file = try fixture.file("Source/data.txt")
    try FileManager.default.setAttributes([.posixPermissions: 0o640], ofItemAtPath: file.path)
    let bytes = Array("metadata".utf8)
    #expect(bytes.withUnsafeBytes { setxattr(file.path, "com.macexplorer.test", $0.baseAddress, $0.count, 0, 0) } == 0)
    try FileManager.default.createSymbolicLink(atPath: source.appendingPathComponent("link").path, withDestinationPath: "data.txt")
    let destination = try fixture.folder("Destination")
    let operations = try fixture.operations()
    let result = try await operations.transfer([source], to: destination, mode: .copy, collision: { _, _ in .skip }, progress: { _ in })
    #expect(result.record.completed == 1)
    let copied = destination.appendingPathComponent("Source/data.txt")
    #expect(try FileManager.default.attributesOfItem(atPath: copied.path)[.posixPermissions] as? Int == 0o640)
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: destination.appendingPathComponent("Source/link").path) == "data.txt")
    var buffer = [UInt8](repeating: 0, count: 8)
    #expect(getxattr(copied.path, "com.macexplorer.test", &buffer, buffer.count, 0, 0) == 8)
    #expect(buffer == bytes)
}

@Test func undoRefusesChangedFilesOrOccupiedOriginalPaths() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source.txt")
    let destination = try fixture.folder("Destination")
    let operations = try fixture.operations()
    let result = try await operations.transfer([source], to: destination, mode: .move, collision: { _, _ in .skip }, progress: { _ in })
    _ = try fixture.file("source.txt", contents: "external")
    await #expect(throws: (any Error).self) { try await operations.undo(result.undo) }
    try FileManager.default.removeItem(at: source)
    try Data("changed".utf8).write(to: destination.appendingPathComponent("source.txt"))
    await #expect(throws: ExplorerError.self) { try await operations.undo(result.undo) }
    #expect(try String(contentsOf: destination.appendingPathComponent("source.txt"), encoding: .utf8) == "changed")
}

@Test func trashAndUndoRestoreTheSameFile() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source.txt")
    let operations = try fixture.operations()
    let result = try await operations.trash([source])
    #expect(result.record.completed == 1)
    #expect(!FileManager.default.fileExists(atPath: source.path))
    try await operations.undo(result.undo)
    #expect(try String(contentsOf: source, encoding: .utf8) == "fixture content")
}

@Test func reportsPartialFailureAndPersistsTheActualOutcomes() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source.txt")
    let destination = try fixture.folder("Destination")
    let journal = fixture.root.appendingPathComponent("journal.json")
    let operations = try fixture.operations(journal: journal)
    let result = try await operations.transfer([source, fixture.root.appendingPathComponent("missing.txt")], to: destination, mode: .copy, collision: { _, _ in .skip }, progress: { _ in })
    #expect(result.record.completed == 1)
    #expect(result.record.failed == 1)
    let records = try await operations.previousRecords()
    #expect(records[0].items[0].outcome == .completed)
    #expect(records[0].items[1].outcome == .failed)
    #expect(try FileManager.default.contentsOfDirectory(at: destination, includingPropertiesForKeys: nil).map(\.lastPathComponent) == ["source.txt"])
}

@Test func interruptedJournalReportsStagingLocations() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let journal = fixture.root.appendingPathComponent("journal.json")
    let staging = fixture.root.appendingPathComponent(".partial")
    let record = OperationRecord(id: UUID(), title: "Copy", started: Date(), items: [OperationItem(source: fixture.root, staging: staging, outcome: .running)])
    try JSONEncoder().encode([record]).write(to: journal)
    let records = try await FileOperations(journal: journal).previousRecords()
    #expect(records[0].items[0].outcome == .failed)
    #expect(records[0].items[0].staging == staging)
    #expect(records[0].items[0].message?.contains("Interrupted") == true)
}

@Test func cancellationPreservesCompletedCopiesAndUnprocessedSources() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let first = try fixture.file("first.txt")
    let second = try fixture.file("second.txt")
    let destination = try fixture.folder("Destination")
    let operations = try fixture.operations()
    let task = Task {
        try await operations.transfer([first, second], to: destination, mode: .copy, collision: { _, _ in .skip }, progress: { record in
            if record.completed == 1 { withUnsafeCurrentTask { $0?.cancel() } }
        })
    }
    let result = try await task.value
    #expect(result.record.items[0].outcome == .completed)
    #expect(result.record.items[1].outcome == .cancelled)
    #expect(FileManager.default.fileExists(atPath: destination.appendingPathComponent("first.txt").path))
    #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent("second.txt").path))
    #expect(FileManager.default.fileExists(atPath: first.path))
    #expect(FileManager.default.fileExists(atPath: second.path))
}

@Test func operationsRemainExclusiveWhileWaitingForCollisionChoice() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("source.txt")
    let destination = try fixture.folder("Destination")
    _ = try fixture.file("Destination/source.txt")
    let operations = try fixture.operations()
    let result = try await operations.transfer([source], to: destination, mode: .copy, collision: { _, _ in
        await #expect(throws: ExplorerError.self) { try await operations.createFolder(in: destination, name: "Concurrent") }
        return .skip
    }, progress: { _ in })
    #expect(result.record.items[0].outcome == .skipped)
    #expect(!FileManager.default.fileExists(atPath: destination.appendingPathComponent("Concurrent").path))
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_VOLUME"] != nil))
func verifiedCrossVolumeMovePreservesPackagesAndCanBeUndone() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let volume = URL(fileURLWithPath: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_VOLUME"]!)
    let destination = volume.appendingPathComponent("Fixture-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: destination) }
    let source = try fixture.folder("Example.bundle")
    let content = try fixture.file("Example.bundle/data.txt", contents: String(repeating: "payload", count: 100_000))
    let expected = try Data(contentsOf: content)
    try FileManager.default.createSymbolicLink(atPath: source.appendingPathComponent("link").path, withDestinationPath: "data.txt")
    let sourceVolume = try #require(try source.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
    let targetVolume = try #require(try destination.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
    try #require(sourceVolume != targetVolume)
    let operations = try fixture.operations()
    let result = try await operations.transfer([source], to: destination, mode: .move, collision: { _, _ in .skip }, progress: { _ in })
    #expect(result.record.completed == 1)
    #expect(!FileManager.default.fileExists(atPath: source.path))
    #expect(try Data(contentsOf: destination.appendingPathComponent("Example.bundle/data.txt")) == expected)
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: destination.appendingPathComponent("Example.bundle/link").path) == "data.txt")
    try await operations.undo(result.undo)
    #expect(try Data(contentsOf: content) == expected)
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: source.appendingPathComponent("link").path) == "data.txt")
    #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
}
