import Foundation
import Darwin
import Synchronization
import Testing
@testable import ExplorerCore

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_SOURCE_MUTATION_VOLUME"] != nil))
func movePreservesSourceChangedDuringStagingVerification() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["MACEXPLORER_TEST_SOURCE_MUTATION_VOLUME"])
    try #require(path.hasPrefix("/"))
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let manager = FileManager.default
    let destination = URL(fileURLWithPath: path)
        .appendingPathComponent("Fixture-\(UUID().uuidString)", isDirectory: true)
    try manager.createDirectory(at: destination, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: destination) }
    let source = try fixture.file("source.txt", contents: "original source bytes")
    let originalBytes = try Data(contentsOf: source)
    let changedBytes = Data("modified source bytes".utf8)
    try #require(originalBytes != changedBytes && originalBytes.count == changedBytes.count)
    let sourceValues = try source.resourceValues(forKeys: [.volumeIdentifierKey, .volumeSupportsAccessPermissionsKey])
    let targetValues = try destination.resourceValues(forKeys: [.volumeIdentifierKey, .volumeSupportsAccessPermissionsKey])
    let sourceVolume = try #require(sourceValues.volumeIdentifier as? NSObject)
    let targetVolume = try #require(targetValues.volumeIdentifier as? NSObject)
    try #require(sourceVolume != targetVolume)
    var fileSystem = statfs()
    try #require(statfs(source.path, &fileSystem) == 0)
    let sourceFormat = withUnsafeBytes(of: fileSystem.f_fstypename) {
        String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
    }
    try #require(sourceFormat == "apfs")
    let operations = try fixture.operations()
    let control = try await operations.transfer([source], to: destination, mode: .copy,
        collision: { _, _ in .skip }, progress: { _ in })
    try #require(control.record.completed == 1 && control.undo.count == 1)
    let controlTarget = destination.appendingPathComponent(source.lastPathComponent)
    try #require(try Data(contentsOf: controlTarget) == originalBytes)
    let presentedMode = try #require(try manager.attributesOfItem(atPath: controlTarget.path)[.posixPermissions] as? Int)
    let sourceMode = try #require(try manager.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int)
    if sourceMode != presentedMode {
        try #require(sourceValues.volumeSupportsAccessPermissions == true)
        try #require(targetValues.volumeSupportsAccessPermissions == false)
        // Match the observed COPY mode so permission loss cannot mask the content mutation.
        try manager.setAttributes([.posixPermissions: presentedMode], ofItemAtPath: source.path)
    }
    try #require(try manager.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int == presentedMode)
    try await operations.undo(control.undo)
    try #require(try manager.contentsOfDirectory(atPath: destination.path).isEmpty)
    try #require(try Data(contentsOf: source) == originalBytes)

    struct Mutation: Sendable {
        var attempted = false
        var written = false
        var modeAfterWrite: Int?
        var failure: String?
    }
    let mutation = Mutex(Mutation())
    let result = try await operations.transfer([source], to: destination, mode: .move,
        collision: { _, _ in .skip }, progress: { record in
            guard let update = record.transferProgress, update.phase == "verifying",
                  let currentPath = update.currentPath else { return }
            let current = URL(fileURLWithPath: currentPath).standardizedFileURL
            guard current.deletingLastPathComponent() == destination.standardizedFileURL,
                  current.lastPathComponent.hasPrefix(".mac-explorer-copy-"),
                  record.items.first?.staging?.standardizedFileURL == current else { return }
            let shouldMutate = mutation.withLock {
                guard !$0.attempted else { return false }
                $0.attempted = true
                return true
            }
            guard shouldMutate else { return }
            // Source fingerprinting has returned before this staging fingerprint callback is awaited.
            do {
                let writer = try FileHandle(forWritingTo: source)
                defer { try? writer.close() }
                try writer.write(contentsOf: changedBytes)
                try writer.synchronize()
                let mode = try #require(try FileManager.default.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int)
                mutation.withLock {
                    $0.written = true
                    $0.modeAfterWrite = mode
                }
            } catch {
                mutation.withLock { $0.failure = error.localizedDescription }
            }
        })
    let observed = mutation.withLock { $0 }
    try #require(observed.attempted, "The staging fingerprint callback must run; no timing fallback is permitted.")
    try #require(observed.failure == nil)
    try #require(observed.written && observed.modeAfterWrite == presentedMode)
    try #require(result.record.items.count == 1)
    let item = try #require(result.record.items.first)
    #expect(item.outcome == .failed || item.outcome == .cancelled)
    #expect(result.record.completed == 0)
    #expect(result.undo.isEmpty)
    #expect(item.staging == nil)
    let remaining = try manager.contentsOfDirectory(atPath: destination.path)
    #expect(!remaining.contains { $0.hasPrefix(".mac-explorer-copy-") })
    try #require(manager.fileExists(atPath: source.path), "A changed source must survive the MOVE attempt.")
    #expect(try Data(contentsOf: source) == changedBytes)
    #expect(try manager.attributesOfItem(atPath: source.path)[.posixPermissions] as? Int == presentedMode)
}
