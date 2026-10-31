import Foundation
import Darwin
import Testing
@testable import ExplorerCore

private struct FileUndoReportingFixture: Sendable {
    let root: URL
    let operations = FileOperations()
    var a: URL { root.appendingPathComponent("a.txt") }
    var b: URL { root.appendingPathComponent("b.txt") }

    init() throws {
        let temporary = FileManager.default.temporaryDirectory
        var volume = statfs()
        try #require(statfs(temporary.path, &volume) == 0)
        let format = withUnsafeBytes(of: volume.f_fstypename) {
            String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self)
        }
        try #require(format == "apfs", "These owned fixtures require APFS.")
        root = temporary.appendingPathComponent("FileUndoReporting-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }

    func cleanup() {
        for file in [a, b] { _ = unlink(file.path) }
        _ = rmdir(root.path)
    }
}

@Test
private func undoReportingCompletesInReverseOriginalOrder() async throws {
    let fixture = try FileUndoReportingFixture()
    defer { fixture.cleanup() }
    let a = try await fixture.operations.createFile(in: fixture.root, name: "a.txt", contents: Data("A".utf8))
    let b = try await fixture.operations.createFile(in: fixture.root, name: "b.txt", contents: Data("B".utf8))
    let report = await fixture.operations.undoReporting([a, b])
    #expect(report.originalActions.map(\.recordedLocation) == [fixture.a, fixture.b])
    #expect(report.originalActions.map(\.fingerprint) == [a.fingerprint, b.fingerprint])
    #expect(report.originalActions.allSatisfy { $0.recordedMoveDestination == nil })
    #expect(report.completedOriginalIndices == [1, 0])
    #expect(report.failedOrUncertainOriginalIndex == nil)
    #expect(report.unstartedOriginalIndices.isEmpty)
    #expect(report.rejectionPhase == nil && report.originalError == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: fixture.root.path).isEmpty)
}

@Test(arguments: [false, true])
private func changedReceiptRejectsWholeUndoGroupBeforeStarting(reporting: Bool) async throws {
    let fixture = try FileUndoReportingFixture()
    defer { fixture.cleanup() }
    let aBytes = Data("original A".utf8), changed = Data("changed B".utf8)
    let a = try await fixture.operations.createFile(in: fixture.root, name: "a.txt", contents: aBytes)
    let b = try await fixture.operations.createFile(in: fixture.root, name: "b.txt", contents: Data("original B".utf8))
    try changed.write(to: fixture.b)
    var rejected = false
    do {
        if reporting {
            let report = await fixture.operations.undoReporting([a, b])
            #expect(report.originalActions.map(\.recordedLocation) == [fixture.a, fixture.b])
            #expect(report.originalActions.map(\.fingerprint) == [a.fingerprint, b.fingerprint])
            #expect(report.completedOriginalIndices.isEmpty)
            #expect(report.failedOrUncertainOriginalIndex == nil)
            #expect(report.unstartedOriginalIndices == [0, 1])
            #expect(report.rejectionPhase == .preflight)
            if let error = report.originalError { throw error }
        } else {
            try await fixture.operations.undo([a, b])
        }
    } catch ExplorerError.changedSinceOperation {
        rejected = true
    }
    #expect(rejected)
    #expect(try Data(contentsOf: fixture.a) == aBytes)
    #expect(try Data(contentsOf: fixture.b) == changed)
}

@Test(arguments: [false, true])
private func occupiedUndoDestinationRejectsBeforeStarting(reporting: Bool) async throws {
    let fixture = try FileUndoReportingFixture()
    defer { fixture.cleanup() }
    let original = Data("original".utf8), occupant = Data("occupant".utf8)
    _ = try await fixture.operations.createFile(in: fixture.root, name: "a.txt", contents: original)
    let action = try await fixture.operations.rename(fixture.a, to: "b.txt")
    try occupant.write(to: fixture.a)
    var rejected = false
    do {
        if reporting {
            let report = await fixture.operations.undoReporting([action])
            #expect(report.originalActions.map(\.recordedLocation) == [fixture.b])
            #expect(report.originalActions.map(\.recordedMoveDestination) == [fixture.a])
            #expect(report.originalActions.first?.fingerprint == action.fingerprint)
            #expect(report.completedOriginalIndices.isEmpty)
            #expect(report.failedOrUncertainOriginalIndex == nil)
            #expect(report.unstartedOriginalIndices == [0])
            #expect(report.rejectionPhase == .preflight)
            if let error = report.originalError { throw error }
        } else {
            try await fixture.operations.undo([action])
        }
    } catch let error as CocoaError {
        #expect(error.code == .fileWriteFileExists)
        rejected = true
    }
    #expect(rejected)
    #expect(try Data(contentsOf: fixture.a) == occupant)
    #expect(try Data(contentsOf: fixture.b) == original)
}

@Test(arguments: [false, true])
private func cancelledUndoPreservesCancellationIdentity(reporting: Bool) async throws {
    let fixture = try FileUndoReportingFixture()
    defer { fixture.cleanup() }
    let bytes = Data("original".utf8)
    let action = try await fixture.operations.createFile(in: fixture.root, name: "a.txt", contents: bytes)
    let cancelled = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        do {
            if reporting {
                let report = await fixture.operations.undoReporting([action])
                #expect(report.originalActions.map(\.recordedLocation) == [fixture.a])
                #expect(report.completedOriginalIndices.isEmpty)
                #expect(report.failedOrUncertainOriginalIndex == nil)
                #expect(report.unstartedOriginalIndices == [0])
                #expect(report.rejectionPhase == .preflight)
                if let error = report.originalError { throw error }
            } else {
                try await fixture.operations.undo([action])
            }
            return false
        } catch is CancellationError {
            return true
        } catch {
            Issue.record("Cancellation identity changed: \(error)")
            return false
        }
    }
    #expect(await cancelled.value)
    #expect(try Data(contentsOf: fixture.a) == bytes)
}

@Test
private func emptyUndoReportHasNoRejection() async throws {
    let operations = FileOperations()
    let report = await operations.undoReporting([])
    #expect(report.originalActions.isEmpty && report.completedOriginalIndices.isEmpty)
    #expect(report.failedOrUncertainOriginalIndex == nil && report.unstartedOriginalIndices.isEmpty)
    #expect(report.rejectionPhase == nil && report.originalError == nil)
    try await operations.undo([])
}
