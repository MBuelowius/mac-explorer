import Foundation
import Testing
@testable import ExplorerCore

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_PERMISSION_VOLUME"] != nil))
func permissionLimitedMoveReportsContextPreservesSourceAndContinues() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["MACEXPLORER_TEST_PERMISSION_VOLUME"])
    try #require(path.hasPrefix("/"))
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let manager = FileManager.default
    let volume = URL(fileURLWithPath: path)
    let destination = volume.appendingPathComponent("Fixture-\(UUID().uuidString)", isDirectory: true)
    try manager.createDirectory(at: destination, withIntermediateDirectories: false)
    defer { try? manager.removeItem(at: destination) }
    let first = try fixture.file("first.txt", contents: "permission-limited source")
    let second = try fixture.file("second.txt", contents: "successful batch item")
    let firstBytes = try Data(contentsOf: first), secondBytes = try Data(contentsOf: second)
    let sourceValues = try first.resourceValues(forKeys: [.volumeIdentifierKey, .volumeSupportsAccessPermissionsKey])
    let targetValues = try destination.resourceValues(forKeys: [.volumeIdentifierKey, .volumeSupportsAccessPermissionsKey])
    let sourceVolume = try #require(sourceValues.volumeIdentifier as? NSObject)
    let targetVolume = try #require(targetValues.volumeIdentifier as? NSObject)
    try #require(sourceVolume != targetVolume)
    try #require(sourceValues.volumeSupportsAccessPermissions == true)
    try #require(targetValues.volumeSupportsAccessPermissions == false)
    let operations = try fixture.operations()
    let control = try await operations.transfer([first], to: destination, mode: .copy,
        collision: { _, _ in .skip }, progress: { _ in })
    try #require(control.record.completed == 1 && control.undo.count == 1)
    let controlTarget = destination.appendingPathComponent(first.lastPathComponent)
    let presentedMode = try #require(try manager.attributesOfItem(atPath: controlTarget.path)[.posixPermissions] as? Int)
    try await operations.undo(control.undo)
    try #require(try manager.contentsOfDirectory(atPath: destination.path).isEmpty)

    // Derive both inputs from the actual copied-file mode rather than a filesystem-specific constant.
    let incompatibleMode = presentedMode ^ 0o100
    try manager.setAttributes([.posixPermissions: incompatibleMode], ofItemAtPath: first.path)
    try manager.setAttributes([.posixPermissions: presentedMode], ofItemAtPath: second.path)
    try #require(try manager.attributesOfItem(atPath: first.path)[.posixPermissions] as? Int == incompatibleMode)
    try #require(try manager.attributesOfItem(atPath: second.path)[.posixPermissions] as? Int == presentedMode)
    let result = try await operations.transfer([first, second], to: destination, mode: .move,
        collision: { _, _ in .skip }, progress: { _ in })
    try #require(result.record.items.count == 2)
    let failed = result.record.items[0], completed = result.record.items[1]
    #expect(failed.outcome == .failed)
    #expect(failed.message == ExplorerError.verificationFailedOnVolumeWithoutPOSIXPermissions.localizedDescription)
    #expect(failed.staging == nil)
    #expect(try Data(contentsOf: first) == firstBytes)
    #expect(try manager.attributesOfItem(atPath: first.path)[.posixPermissions] as? Int == incompatibleMode)
    try #require(completed.outcome == .completed)
    #expect(result.record.failed == 1 && result.record.completed == 1)
    #expect(!manager.fileExists(atPath: second.path))
    let secondTarget = destination.appendingPathComponent(second.lastPathComponent)
    #expect(try manager.contentsOfDirectory(atPath: destination.path) == [second.lastPathComponent])
    #expect(try Data(contentsOf: secondTarget) == secondBytes)
    #expect(try manager.attributesOfItem(atPath: secondTarget.path)[.posixPermissions] as? Int == presentedMode)
    try #require(result.undo.count == 1)
    #expect(result.undo[0].location == secondTarget)
    try await operations.undo(result.undo)
    #expect(try manager.contentsOfDirectory(atPath: destination.path).isEmpty)
    #expect(try Data(contentsOf: second) == secondBytes)
    #expect(try manager.attributesOfItem(atPath: second.path)[.posixPermissions] as? Int == presentedMode)

    let guardedCopy = try await operations.transfer([second], to: destination, mode: .copy,
        collision: { _, _ in .skip }, progress: { _ in })
    try #require(guardedCopy.record.completed == 1 && guardedCopy.undo.count == 1)
    let changed = Data("changed after receipt".utf8)
    try changed.write(to: secondTarget)
    do {
        try await operations.undo(guardedCopy.undo)
        Issue.record("Undo must reject a changed destination before reading capability context.")
    } catch let error as ExplorerError {
        switch error {
        case .changedSinceOperation: break
        default: Issue.record("The identity guard must retain its generic verification error.")
        }
    }
    #expect(try Data(contentsOf: secondTarget) == changed)
    #expect(try Data(contentsOf: second) == secondBytes)
    #expect(try Data(contentsOf: first) == firstBytes)
    try manager.removeItem(at: secondTarget)
    #expect(try manager.contentsOfDirectory(atPath: destination.path).isEmpty)
}

@Test func transferVerificationFailureReportsExplicitlyUnsupportedPermissions() {
    let error = FileOperations.transferVerificationError(targetSupportsAccessPermissions: false)
    guard case .verificationFailedOnVolumeWithoutPOSIXPermissions = error else {
        Issue.record("An explicitly unsupported destination must provide permission capability context.")
        return
    }
}

@Test(arguments: [true, nil] as [Bool?])
func transferVerificationFailurePreservesGenericErrorForSupportedOrUnknownPermissions(support: Bool?) {
    let error = FileOperations.transferVerificationError(targetSupportsAccessPermissions: support)
    guard case .changedSinceOperation = error else {
        Issue.record("Supported or unknown destination capabilities must preserve the generic verification failure.")
        return
    }
    #expect(error.localizedDescription == "The item could not be verified and was left in place.")
}

@Test func transferVerificationDiagnosticDescribesCapabilityWithoutAssigningCause() {
    let error = FileOperations.transferVerificationError(targetSupportsAccessPermissions: false)
    #expect(error.localizedDescription == "The copied item could not be verified. The destination volume reports no support for setting POSIX permissions.")
    #expect(ExplorerError.changedSinceOperation.localizedDescription == "The item could not be verified and was left in place.")
}
