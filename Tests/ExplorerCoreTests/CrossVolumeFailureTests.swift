import Foundation
import Darwin
import Synchronization
import Testing
@testable import ExplorerCore

@Test(.enabled(if: ProcessInfo.processInfo.environment["MACEXPLORER_TEST_FULL_VOLUME"] != nil))
func crossVolumeFullDiskPreservesSourceAndAllowsRetry() async throws {
    let volumePath = try #require(ProcessInfo.processInfo.environment["MACEXPLORER_TEST_FULL_VOLUME"])
    try #require(volumePath.hasPrefix("/"))
    let manager = FileManager.default
    let volume = URL(fileURLWithPath: volumePath)
    let block = Data(repeating: 0x61, count: 8 * 1_048_576)

    // Share the bounded volume sequentially so one case cannot fill another's destination.
    for (mode, replaceExisting) in [(TransferMode.copy, false), (.copy, true), (.move, false), (.move, true)] {
        let fixture = try Fixture()
        defer { fixture.cleanup() }
        let destination = volume.appendingPathComponent("Fixture-\(UUID().uuidString)")
        try manager.createDirectory(at: destination, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: destination) }
        let source = try fixture.folder("source")
        let sourceVolume = try #require(try source.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier as? NSObject)
        let values = try destination.resourceValues(forKeys: [.volumeIdentifierKey, .volumeAvailableCapacityKey])
        let targetVolume = try #require(values.volumeIdentifier as? NSObject)
        try #require(sourceVolume != targetVolume)
        let available = try #require(values.volumeAvailableCapacity)
        try #require(available >= 64 * 1_048_576 && available <= 192 * 1_048_576)
        let blockCount = available / block.count + 2
        let payload = source.appendingPathComponent("data.bin")
        try Data().write(to: payload, options: .withoutOverwriting)
        let writer = try FileHandle(forWritingTo: payload)
        do {
            defer { try? writer.close() }
            for _ in 0..<blockCount { try writer.write(contentsOf: block) }
            try writer.synchronize()
        }
        let link = source.appendingPathComponent("link")
        try manager.createSymbolicLink(atPath: link.path, withDestinationPath: "data.bin")
        let retrySource = try fixture.file("retry.txt", contents: "recovery payload")
        let retryBytes = try Data(contentsOf: retrySource)
        let operations = try fixture.operations()

        // Establish that this filesystem accepts a normal native copy before testing exhaustion.
        let control = try await operations.transfer([retrySource], to: destination, mode: .copy,
            collision: { _, _ in .skip }, progress: { _ in })
        try #require(control.record.completed == 1 && control.undo.count == 1)
        try await operations.undo(control.undo)
        try #require(try manager.contentsOfDirectory(atPath: destination.path).isEmpty)

        let existingTarget = destination.appendingPathComponent(source.lastPathComponent, isDirectory: true)
        let originalMarker = existingTarget.appendingPathComponent("original.bin")
        let originalBytes = Data([0x00, 0x42, 0xff, 0x17])
        if replaceExisting {
            try manager.createDirectory(at: existingTarget, withIntermediateDirectories: false)
            try originalBytes.write(to: originalMarker, options: .withoutOverwriting)
        }

        let collisionCalls = Mutex<Int>(0)
        let copiedBytes = Mutex<Int64>(0)
        let result = try await operations.transfer([source], to: destination, mode: mode,
            collision: { collisionSource, collisionTarget in
                collisionCalls.withLock { $0 += 1 }
                #expect(collisionSource == source)
                #expect(collisionTarget == existingTarget)
                return replaceExisting ? .replace : .skip
            }, progress: { record in
                copiedBytes.withLock { $0 = max($0, record.transferProgress?.completedBytes ?? 0) }
            })
        try #require(result.record.items.count == 1)
        let item = try #require(result.record.items.first)
        #expect(item.outcome == .failed)
        #expect(result.record.completed == 0 && result.record.failed == 1)
        #expect(item.message == POSIXError(.ENOSPC).localizedDescription)
        #expect(result.undo.isEmpty)
        #expect(copiedBytes.withLock { $0 } > 0)
        #expect(collisionCalls.withLock { $0 } == (replaceExisting ? 1 : 0))
        #expect(item.staging == nil)
        try #require(try manager.contentsOfDirectory(atPath: destination.path) == (replaceExisting ? [source.lastPathComponent] : []))
        if replaceExisting {
            try #require(try manager.contentsOfDirectory(atPath: existingTarget.path) == [originalMarker.lastPathComponent])
            try #require(try Data(contentsOf: originalMarker) == originalBytes)
        }
        #expect(try manager.destinationOfSymbolicLink(atPath: link.path) == "data.bin")
        let reader = try FileHandle(forReadingFrom: payload)
        do {
            defer { try? reader.close() }
            for _ in 0..<blockCount { #expect(try reader.read(upToCount: block.count) == block) }
            #expect(try reader.read(upToCount: 1) == nil)
        }

        if replaceExisting { try manager.removeItem(at: existingTarget) }
        let retry = try await operations.transfer([retrySource], to: destination, mode: .copy,
            collision: { _, _ in .skip }, progress: { _ in })
        #expect(retry.record.completed == 1 && retry.record.failed == 0)
        #expect(try Data(contentsOf: destination.appendingPathComponent("retry.txt")) == retryBytes)
        #expect(try Data(contentsOf: retrySource) == retryBytes)
        try #require(retry.undo.count == 1)
        var expectedBatchPermissions: Int?
        if !replaceExisting && mode == .move {
            let copied = destination.appendingPathComponent(retrySource.lastPathComponent)
            let sourcePermissions = try #require(try manager.attributesOfItem(atPath: retrySource.path)[.posixPermissions] as? Int)
            let copiedPermissions = try #require(try manager.attributesOfItem(atPath: copied.path)[.posixPermissions] as? Int)
            if sourcePermissions != copiedPermissions {
                let sourceSupport = try retrySource.resourceValues(forKeys: [.volumeSupportsAccessPermissionsKey]).volumeSupportsAccessPermissions
                let targetSupport = try copied.resourceValues(forKeys: [.volumeSupportsAccessPermissionsKey]).volumeSupportsAccessPermissions
                try #require(sourceSupport == true && targetSupport == false)
                // Isolate continuation from permission loss on a filesystem that cannot store POSIX modes.
                try manager.setAttributes([.posixPermissions: copiedPermissions], ofItemAtPath: retrySource.path)
            }
            try #require(try manager.attributesOfItem(atPath: retrySource.path)[.posixPermissions] as? Int == copiedPermissions)
            expectedBatchPermissions = copiedPermissions
        }
        try await operations.undo(retry.undo)
        #expect(try manager.contentsOfDirectory(atPath: destination.path).isEmpty)

        if !replaceExisting {
            try #require(try manager.contentsOfDirectory(atPath: destination.path).isEmpty)
            let batch = try await operations.transfer([source, retrySource], to: destination, mode: mode,
                collision: { _, _ in .skip }, progress: { _ in })
            try #require(batch.record.items.count == 2)
            let failed = batch.record.items[0]
            let completed = batch.record.items[1]
            #expect(failed.source == source)
            #expect(failed.outcome == .failed)
            #expect(failed.message == POSIXError(.ENOSPC).localizedDescription)
            #expect(failed.staging == nil)
            #expect(completed.source == retrySource)
            #expect(completed.message == nil)
            try #require(completed.outcome == .completed, "Second item in \(mode.rawValue) batch")
            #expect(batch.record.completed == 1 && batch.record.failed == 1)
            let completedTarget = destination.appendingPathComponent(retrySource.lastPathComponent)
            #expect(completed.destination == completedTarget)
            #expect(try Data(contentsOf: completedTarget) == retryBytes)
            if let expectedBatchPermissions {
                #expect(try manager.attributesOfItem(atPath: completedTarget.path)[.posixPermissions] as? Int == expectedBatchPermissions)
            }
            #expect(try manager.contentsOfDirectory(atPath: destination.path) == [retrySource.lastPathComponent])
            #expect(try manager.contentsOfDirectory(atPath: source.path).sorted() == ["data.bin", "link"])
            #expect(try manager.destinationOfSymbolicLink(atPath: link.path) == "data.bin")
            if mode == .copy {
                #expect(try Data(contentsOf: retrySource) == retryBytes)
            } else {
                #expect(!manager.fileExists(atPath: retrySource.path))
            }
            try #require(batch.undo.count == 1)
            #expect(batch.undo[0].location == completedTarget)
            try await operations.undo(batch.undo)
            #expect(try manager.contentsOfDirectory(atPath: destination.path).isEmpty)
            #expect(try Data(contentsOf: retrySource) == retryBytes)
            if let expectedBatchPermissions {
                #expect(try manager.attributesOfItem(atPath: retrySource.path)[.posixPermissions] as? Int == expectedBatchPermissions)
            }
            #expect(try manager.destinationOfSymbolicLink(atPath: link.path) == "data.bin")
            let batchReader = try FileHandle(forReadingFrom: payload)
            do {
                defer { try? batchReader.close() }
                for _ in 0..<blockCount { #expect(try batchReader.read(upToCount: block.count) == block) }
                #expect(try batchReader.read(upToCount: 1) == nil)
            }
        }
    }
}
