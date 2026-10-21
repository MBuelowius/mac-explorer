import Foundation

public enum ArchiveOperations {
    public static func preparationRecord(sources: [URL], extracting: Bool) -> OperationRecord {
        OperationRecord(id: UUID(), title: extracting ? "Extract ZIP" : "Compress to ZIP", started: Date(),
                        items: sources.map { OperationItem(source: $0, outcome: .running) })
    }

    public static func compress(_ sources: [URL], in workspace: URL) throws -> URL {
        guard !sources.isEmpty else { throw ExplorerError.invalidName }
        let payload = workspace.appendingPathComponent("payload", isDirectory: true)
        try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: false)
        var names = Set<String>()
        for source in sources {
            try Task.checkCancellation()
            guard names.insert(source.lastPathComponent.lowercased()).inserted else {
                throw NSError(domain: "Archive", code: 1, userInfo: [NSLocalizedDescriptionKey: "Selected items have duplicate names."])
            }
            try FileManager.default.copyItem(at: source, to: payload.appendingPathComponent(source.lastPathComponent))
        }
        let name = sources.count == 1 ? sources[0].lastPathComponent + ".zip" : "Archive.zip"
        let output = workspace.appendingPathComponent(name)
        try run("/usr/bin/ditto", ["-c", "-k", "--sequesterRsrc", payload.path, output.path])
        return output
    }

    public static func extract(_ source: URL, in workspace: URL) throws -> URL {
        let snapshot = workspace.appendingPathComponent(".input-\(UUID().uuidString).zip")
        try FileManager.default.copyItem(at: source, to: snapshot)
        defer { try? FileManager.default.removeItem(at: snapshot) }
        try validateZIP(Data(contentsOf: snapshot, options: .mappedIfSafe))
        let name = source.deletingPathExtension().lastPathComponent
        let output = workspace.appendingPathComponent(name.isEmpty ? "Archive" : name, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: false)
        try run("/usr/bin/ditto", ["-x", "-k", snapshot.path, output.path])
        return output
    }

    // Reject links and ambiguous paths before ditto can write archive contents.
    public static func validateZIP(_ data: Data) throws {
        func invalid() -> NSError { NSError(domain: "Archive", code: 2, userInfo: [NSLocalizedDescriptionKey: "This ZIP is damaged or contains unsupported or unsafe paths, links, or encryption."]) }
        func number(_ offset: Int, _ count: Int) throws -> Int {
            guard offset >= 0, offset <= data.count - count else { throw invalid() }
            return (0..<count).reduce(0) { $0 | Int(data[offset + $1]) << ($1 * 8) }
        }
        guard data.count >= 22 else { throw invalid() }
        var end: Int?
        for offset in stride(from: data.count - 22, through: max(0, data.count - 65_557), by: -1) {
            if try number(offset, 4) == 0x06054b50, offset + 22 + (try number(offset + 20, 2)) == data.count { end = offset; break }
        }
        guard let end, try number(end + 4, 4) == 0 else { throw invalid() }
        let count = try number(end + 10, 2)
        guard count != 65535, try number(end + 8, 2) == count else { throw invalid() }
        var cursor = try number(end + 16, 4)
        let centralEnd = cursor + (try number(end + 12, 4))
        guard centralEnd == end else { throw invalid() }
        for _ in 0..<count {
            guard try number(cursor, 4) == 0x02014b50 else { throw invalid() }
            let length = try number(cursor + 28, 2)
            let start = cursor + 46
            guard start + length <= data.count else { throw invalid() }
            let bytes = data.subdata(in: start..<(start + length))
            guard let name = String(data: bytes, encoding: .utf8), !name.isEmpty,
                  !name.hasPrefix("/"), !name.contains("\\"), !name.contains("\0"),
                  !name.split(separator: "/", omittingEmptySubsequences: false).contains(".."),
                  !(name.split(separator: "/").first?.contains(":") ?? false),
                  try number(cursor + 8, 2) & 1 == 0,
                  [0, 0x8000, 0x4000].contains(try (number(cursor + 38, 4) >> 16) & 0xf000) else { throw invalid() }
            let local = try number(cursor + 42, 4)
            guard try number(local, 4) == 0x04034b50, try number(local + 26, 2) == length,
                  local + 30 + length <= data.count,
                  data.subdata(in: (local + 30)..<(local + 30 + length)) == bytes else { throw invalid() }
            cursor = start + length + (try number(cursor + 30, 2)) + (try number(cursor + 32, 2))
            guard cursor <= centralEnd else { throw invalid() }
        }
        guard cursor == centralEnd else { throw invalid() }
    }

    private static func run(_ executable: String, _ arguments: [String]) throws {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        // A file avoids filling a pipe while waiting for large archives.
        let log = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        guard FileManager.default.createFile(atPath: log.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        defer { try? FileManager.default.removeItem(at: log) }
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        process.standardError = handle
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        while process.isRunning {
            if Task.isCancelled {
                process.terminate()
                process.waitUntilExit()
                throw CancellationError()
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        process.waitUntilExit()
        try Task.checkCancellation()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: try Data(contentsOf: log).prefix(8192), as: UTF8.self)
            throw NSError(domain: "Archive", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: message.isEmpty ? "The archive operation failed." : message])
        }
    }
}
