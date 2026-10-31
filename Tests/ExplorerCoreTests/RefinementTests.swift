import Foundation
import Testing
@testable import ExplorerCore

@Test func newFilePreservesContentsAndCanBeUndone() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let operations = try fixture.operations()
    let action = try await operations.createFile(in: fixture.root, name: "New.json", contents: FileTemplate.json.contents)
    #expect(try JSONSerialization.jsonObject(with: Data(contentsOf: action.location)) is [String: Any])
    try await operations.undo([action])
    #expect(!FileManager.default.fileExists(atPath: action.location.path))
}

@Test func newFileNeverOverwritesAnExistingFile() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let original = try fixture.file("Existing.txt", contents: "Keep this")
    let operations = try fixture.operations()
    await #expect(throws: (any Error).self) { try await operations.createFile(in: fixture.root, name: "Existing.txt", contents: Data()) }
    #expect(try String(contentsOf: original, encoding: .utf8) == "Keep this")
}

@Test func newFileUndoPreservesLaterEdits() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let operations = try fixture.operations()
    let action = try await operations.createFile(in: fixture.root, name: "Notes.txt", contents: Data())
    try Data("Later edits".utf8).write(to: action.location)
    await #expect(throws: ExplorerError.self) { try await operations.undo([action]) }
    #expect(try String(contentsOf: action.location, encoding: .utf8) == "Later edits")
}

@Test func extensionLabelsPreserveDotfilesAndFolderNames() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let file = try FileEntry(url: fixture.file("project.notes.md"))
    #expect(file.displayName(hidingExtension: true) == "project.notes")
    #expect(file.displayName(hidingExtension: false) == "project.notes.md")
    #expect(try FileEntry(url: fixture.file(".gitignore")).displayName(hidingExtension: true) == ".gitignore")
    #expect(try FileEntry(url: fixture.file("LICENSE")).displayName(hidingExtension: true) == "LICENSE")
    #expect(try FileEntry(url: fixture.folder("Folder.data")).displayName(hidingExtension: true) == "Folder.data")
}

@Test func favoriteDropsReorderAndDeduplicate() {
    let a = URL(fileURLWithPath: "/a"), b = URL(fileURLWithPath: "/b"), c = URL(fileURLWithPath: "/c"), d = URL(fileURLWithPath: "/d")
    var locations = FavoriteLocations([a, b, c])
    locations.insert([c], before: a)
    #expect(locations.urls == [c, a, b])
    locations.insert([a, d, d], before: b)
    #expect(locations.urls == [c, a, d, b])
    locations.insert([b])
    #expect(locations.urls == [c, a, d, b])
    locations.insert([c], before: c)
    #expect(locations.urls == [c, a, d, b])
}

@Test func finderTagsRoundTripAndFilterDirectories() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let tagged = try fixture.file("Tagged.txt")
    let untagged = try fixture.file("Other.txt")
    let tags = [FileTag("Red", color: 6), FileTag("Prüfung 日本語")]
    try FileTags.write(tags, to: tagged)
    #expect(try FileTags.read(tagged) == tags)
    #expect(try tagged.resourceValues(forKeys: [.tagNamesKey]).tagNames?.sorted() == tags.map(\.name).sorted())
    #expect(try FileTags.read(untagged).isEmpty)
    var options = BrowseOptions(); options.tag = "Prüfung 日本語"
    let snapshots = Snapshots()
    try await DirectoryReader().read(fixture.root, options: options) { await snapshots.add($0) }
    let matches = await snapshots.last
    #expect(matches.map { $0.url.standardizedFileURL.path } == [tagged.standardizedFileURL.path])
    try FileTags.write([], to: tagged)
    #expect(try FileTags.read(tagged).isEmpty)
}

@Test func tagsTrimDeduplicateAndRejectInvalidMetadata() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let file = try fixture.file("Tags.txt")
    try FileTags.write([FileTag(" Custom "), FileTag("Custom", color: 4)], to: file)
    #expect(try FileTags.read(file) == [FileTag("Custom")])
    for tag in [FileTag(""), FileTag("Two\nLines"), FileTag("Null\0Name"), FileTag("Bad Color", color: 8)] {
        #expect(throws: ExplorerError.self) { try FileTags.write([tag], to: file) }
    }
    #expect(try FileTags.read(file) == [FileTag("Custom")])
}

@Test func copyingFilesPreservesFinderTags() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let source = try fixture.file("Tagged.txt")
    let destination = try fixture.folder("Destination")
    try FileTags.write([FileTag("Green", color: 2)], to: source)
    let operations = try fixture.operations()
    let result = try await operations.transfer([source], to: destination, mode: .copy, collision: { _, _ in .skip }, progress: { _ in })
    #expect(result.record.completed == 1)
    #expect(try FileTags.read(destination.appendingPathComponent("Tagged.txt")) == [FileTag("Green", color: 2)])
}

@Test func oldBrowseOptionsDecodeWithoutATagFilter() throws {
    let legacy = Data(#"{"showHidden":false,"foldersFirst":true,"sort":"name","ascending":true,"query":"","recursive":false,"kind":"All Kinds"}"#.utf8)
    #expect(try JSONDecoder().decode(BrowseOptions.self, from: legacy).tag == nil)
}

private func git(_ arguments: [String], at root: URL) throws -> String {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
    process.arguments = ["-C", root.path, "-c", "user.name=Explorer Test", "-c", "user.email=explorer@example.invalid", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null"] + arguments
    let output = Pipe()
    process.standardOutput = output
    process.standardError = output
    try process.run()
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw NSError(domain: "TestGit", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: String(decoding: data, as: UTF8.self)]) }
    return String(decoding: data, as: UTF8.self)
}

@Test func gitIgnoresNonRepositoriesAndSupportsUnbornBranches() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let reader = GitRepository()
    #expect(try await reader.inspect(fixture.root) == nil)
    _ = try git(["init", "-b", "main"], at: fixture.root)
    let file = try fixture.file("New file.txt")
    let snapshot = try #require(await reader.inspect(fixture.root))
    #expect(snapshot.branch == "main")
    #expect(snapshot.author == nil)
    #expect(snapshot.message == nil)
    #expect(snapshot.itemStatus(for: file).title == "Untracked")
}

@Test func gitReportsCommitMetadataAndDistinctStagedChanges() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    _ = try git(["init", "-b", "main"], at: fixture.root)
    let file = try fixture.file("Tracked.txt")
    _ = try git(["add", "."], at: fixture.root)
    _ = try git(["commit", "-m", "Initial fixture"], at: fixture.root)
    try Data("Modified".utf8).write(to: file)
    let reader = GitRepository()
    var snapshot = try #require(await reader.inspect(fixture.root))
    #expect(snapshot.author == "Explorer Test")
    #expect(snapshot.message == "Initial fixture")
    #expect(snapshot.committed != nil)
    #expect(snapshot.itemStatus(for: file).title == "Modified")
    _ = try git(["add", "Tracked.txt"], at: fixture.root)
    try Data("Modified again".utf8).write(to: file)
    snapshot = try #require(await reader.inspect(fixture.root))
    #expect(snapshot.itemStatus(for: file).title == "Staged, modified")
}

@Test func gitHandlesUnicodeRenamesAndNestedFolders() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    _ = try git(["init", "-b", "main"], at: fixture.root)
    let child = try fixture.folder("Documents")
    _ = try fixture.file("Documents/Original.txt")
    _ = try git(["add", "."], at: fixture.root)
    _ = try git(["commit", "-m", "Before rename"], at: fixture.root)
    _ = try git(["mv", "Documents/Original.txt", "Documents/Prüfung 日本語.txt"], at: fixture.root)
    let extra = try fixture.file("Documents/Next file.txt")
    let snapshot = try #require(await GitRepository().inspect(child))
    #expect(snapshot.root == fixture.root.resolvingSymlinksInPath())
    #expect(snapshot.itemStatus(for: child.appendingPathComponent("Prüfung 日本語.txt")).title == "Renamed, staged")
    #expect(snapshot.itemStatus(for: extra).title == "Untracked")
    #expect(snapshot.itemStatus(for: child).title == "2 changes")
}

@Test func gitSupportsWorktreesAndDetachedHeads() async throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let repository = try fixture.folder("Repository")
    _ = try git(["init", "-b", "main"], at: repository)
    try Data("Tracked".utf8).write(to: repository.appendingPathComponent("Tracked.txt"))
    _ = try git(["add", "."], at: repository)
    _ = try git(["commit", "-m", "Worktree fixture"], at: repository)
    let worktree = fixture.root.appendingPathComponent("Worktree")
    _ = try git(["worktree", "add", "-b", "feature", worktree.path], at: repository)
    let reader = GitRepository()
    var snapshot = try #require(await reader.inspect(worktree))
    #expect(snapshot.root == worktree.resolvingSymlinksInPath())
    #expect(snapshot.branch == "feature")
    #expect(snapshot.metadata.path.contains("worktrees"))
    _ = try git(["checkout", "--detach"], at: worktree)
    snapshot = try #require(await reader.inspect(worktree))
    #expect(snapshot.branch.hasPrefix("Detached · "))
}

@Test func typedGitStatesPreserveNativePriorityAndFullTitles() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let root = fixture.root.resolvingSymlinksInPath()
    let cases: [(Character, Character, GitItemStatus.Kind, String)] = [
        ("?", "?", .untracked, "Untracked"),
        ("?", "U", .untracked, "Untracked"),
        ("U", "U", .conflict, "Conflict"),
        ("A", "A", .conflict, "Conflict"),
        ("D", "D", .conflict, "Conflict"),
        ("R", " ", .renamed, "Renamed, staged"),
        ("R", "M", .renamed, "Renamed, modified"),
        ("A", " ", .added, "Added, staged"),
        ("A", "M", .added, "Added, modified"),
        ("D", " ", .deleted, "Deleted"),
        ("M", "D", .deleted, "Deleted"),
        ("M", " ", .staged, "Staged"),
        ("M", "M", .staged, "Staged, modified"),
        (" ", "M", .modified, "Modified")
    ]
    for (index, worktree, kind, title) in cases {
        let file = root.appendingPathComponent("Folder/File.txt")
        let change = GitChange(index: index, worktree: worktree)
        let snapshot = GitSnapshot(root: root, metadata: root.appendingPathComponent(".git"),
            branch: "fixture", author: nil, message: nil, committed: nil, changes: [file.path: change])
        let status = snapshot.itemStatus(for: file)
        #expect(status.kind == kind)
        #expect(status.title == title)
        #expect(status.title == change.title)
        #expect(snapshot.itemStatus(for: root.appendingPathComponent("Folder")).kind == .summary(1))
        #expect(snapshot.itemStatus(for: root.appendingPathComponent("Folder")).title == "1 changes")
        #expect(snapshot.itemStatus(for: root.appendingPathComponent("FolderSibling")) == .clean)
        #expect(snapshot.itemStatus(for: root.appendingPathComponent("Clean.txt")) == .clean)
    }
}
