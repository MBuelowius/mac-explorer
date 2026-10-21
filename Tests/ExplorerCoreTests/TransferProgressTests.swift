import Foundation
import Testing
import Darwin
@testable import ExplorerCore

private actor TransferSamples {
    var records: [OperationRecord] = []
    func append(_ record: OperationRecord) { records.append(record) }
}

@Test func transferReportsBytesDuringSingleFileCopy() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let source = fixture.root.appendingPathComponent("large")
    try Data(repeating: 0x61, count: 64 * 1_048_576).write(to: source)
    let destination = try fixture.folder("destination")
    let samples = TransferSamples()
    let result = try await FileOperations().transfer([source], to: destination, mode: .copy,
        collision: { _, _ in .skip }, progress: { await samples.append($0) })
    let records = await samples.records
    let copying = records.compactMap(\.transferProgress).filter { $0.phase == "copying" }
    #expect(copying.contains { $0.completedBytes > 0 && $0.completedBytes < 64 * 1_048_576 })
    #expect(records.contains { $0.transferProgress?.phase == "verifying" })
    let bytes = records.compactMap { $0.transferProgress?.completedBytes }
    #expect(zip(bytes, bytes.dropFirst()).allSatisfy { $0 <= $1 })
    #expect(records.last?.finished != nil)
    #expect(records.dropLast().allSatisfy { $0.finished == nil })
    #expect(result.record.completed == 1)
    #expect(try Data(contentsOf: destination.appendingPathComponent("large")) == Data(contentsOf: source))
}

@Test func transferCancellationStopsCopyAndRemovesStaging() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let source = fixture.root.appendingPathComponent("large")
    try Data(repeating: 0x62, count: 128 * 1_048_576).write(to: source)
    let destination = try fixture.folder("destination")
    let task = Task {
        try await FileOperations().transfer([source], to: destination, mode: .copy,
            collision: { _, _ in .skip }, progress: { record in
                if let update = record.transferProgress, update.phase == "copying", update.completedBytes > 0 {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            })
    }
    let result = try await task.value
    #expect(result.record.items.first?.outcome == .cancelled)
    #expect(result.record.items.first?.staging == nil)
    #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
    #expect(FileManager.default.fileExists(atPath: source.path))
}

@Test func transferRecordDecodesLegacyJournal() throws {
    let original = OperationRecord(id: UUID(), title: "Copy", started: Date(), items: [])
    let encoded = try JSONEncoder().encode(original)
    var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    object.removeValue(forKey: "transferProgress")
    let decoded = try JSONDecoder().decode(OperationRecord.self, from: JSONSerialization.data(withJSONObject: object))
    #expect(decoded.transferProgress == nil)
    #expect(TransferProgress(completedBytes: 25, totalBytes: 100).fractionCompleted == 0.25)
    #expect(TransferProgress(completedBytes: 0).fractionCompleted == nil)
}

@Test func transferPreservesPackageMetadataAndDoesNotFollowSymlinks() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let package = try fixture.folder("Example.app")
    let file = package.appendingPathComponent("payload")
    try Data("payload".utf8).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0o751], ofItemAtPath: file.path)
    let value = Array("metadata".utf8)
    #expect(value.withUnsafeBytes { setxattr(file.path, "user.transfer-test", $0.baseAddress, $0.count, 0, 0) } == 0)
    try FileManager.default.createSymbolicLink(atPath: package.appendingPathComponent("loop").path, withDestinationPath: ".")
    let destination = try fixture.folder("destination")
    let result = try await FileOperations().transfer([package], to: destination, mode: .copy,
        collision: { _, _ in .skip }, progress: { _ in })
    #expect(result.record.completed == 1)
    let copied = destination.appendingPathComponent("Example.app")
    #expect(try FileManager.default.destinationOfSymbolicLink(atPath: copied.appendingPathComponent("loop").path) == ".")
    let payload = copied.appendingPathComponent("payload")
    #expect((try FileManager.default.attributesOfItem(atPath: payload.path)[.posixPermissions] as? NSNumber)?.intValue == 0o751)
    var bytes = [UInt8](repeating: 0, count: value.count)
    #expect(getxattr(payload.path, "user.transfer-test", &bytes, bytes.count, 0, 0) == value.count)
    #expect(bytes == value)
}

@Test func transferDirectoryAndMultipleSourcesKeepByteProgressMonotonic() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let package = try fixture.folder("directory")
    try Data(repeating: 0x31, count: 8 * 1_048_576).write(to: package.appendingPathComponent("first"))
    try Data(repeating: 0x32, count: 8 * 1_048_576).write(to: package.appendingPathComponent("second"))
    let extra = try fixture.file("extra", contents: "extra")
    let destination = try fixture.folder("destination")
    let samples = TransferSamples()
    let result = try await FileOperations().transfer([package, extra], to: destination, mode: .copy,
        collision: { _, _ in .skip }, progress: { await samples.append($0) })
    let updates = await samples.records.compactMap(\.transferProgress)
    let bytes = updates.map(\.completedBytes)
    #expect(zip(bytes, bytes.dropFirst()).allSatisfy { $0 <= $1 })
    #expect(bytes.last == Int64(16 * 1_048_576 + 5))
    #expect(result.record.completed == 2)
}

@Test func transferCancellationDuringVerificationLeavesNoCommittedCopy() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let source = fixture.root.appendingPathComponent("source")
    try Data(repeating: 0x33, count: 8 * 1_048_576).write(to: source)
    let destination = try fixture.folder("destination")
    let task = Task {
        try await FileOperations().transfer([source], to: destination, mode: .copy,
            collision: { _, _ in .skip }, progress: { record in
                if record.transferProgress?.phase == "verifying" {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            })
    }
    let result = try await task.value
    #expect(result.record.items.first?.outcome == .cancelled)
    #expect(try FileManager.default.contentsOfDirectory(atPath: destination.path).isEmpty)
}

@Test func stoppingAfterMoveCommitPreservesUndo() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let source = fixture.root.appendingPathComponent("source")
    try Data(repeating: 0x37, count: 8 * 1_048_576).write(to: source)
    let destination = try fixture.folder("destination")
    let target = destination.appendingPathComponent("source")
    let operations = FileOperations()
    let task = Task {
        try await operations.transfer([source], to: destination, mode: .move,
            collision: { _, _ in .skip }, progress: { record in
                if record.transferProgress?.currentPath == target.path,
                   !FileManager.default.fileExists(atPath: source.path) {
                    withUnsafeCurrentTask { $0?.cancel() }
                }
            })
    }
    let result = try await task.value
    #expect(result.record.completed == 1)
    #expect(result.undo.count == 1)
    try await operations.undo(result.undo)
    #expect(FileManager.default.fileExists(atPath: source.path))
    #expect(!FileManager.default.fileExists(atPath: target.path))
}
