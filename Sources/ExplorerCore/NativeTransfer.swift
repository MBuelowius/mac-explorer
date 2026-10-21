import Foundation
import Darwin

private final class TransferCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func cancel() { lock.withLock { value = true } }
    var isCancelled: Bool { lock.withLock { value } }
}

private final class CopyContext {
    let cancellation: TransferCancellation
    let emit: @Sendable (TransferProgress) -> Void
    let total: Int64
    let started = Date()
    var completed: Int64 = 0
    var fileBytes: Int64 = 0
    var lastEmittedBytes: Int64 = 0
    var lastEmission = Date.distantPast

    init(_ cancellation: TransferCancellation, total: Int64, emit: @escaping @Sendable (TransferProgress) -> Void) {
        self.cancellation = cancellation
        self.total = total
        self.emit = emit
    }

    func callback(_ what: Int32, _ stage: Int32, _ state: copyfile_state_t?, _ source: UnsafePointer<CChar>?) -> Int32 {
        if cancellation.isCancelled { return COPYFILE_QUIT }
        if stage == COPYFILE_ERR || what == COPYFILE_RECURSE_ERROR { return COPYFILE_QUIT }
        if what == COPYFILE_COPY_DATA {
            if stage == COPYFILE_START { fileBytes = 0 }
            var copied: off_t = 0
            if let state, copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied) == 0 {
                completed += max(0, Int64(copied) - fileBytes)
                fileBytes = max(fileBytes, Int64(copied))
            }
        }
        let now = Date()
        guard completed > lastEmittedBytes,
              lastEmittedBytes == 0 || now.timeIntervalSince(lastEmission) >= 0.03 else { return COPYFILE_CONTINUE }
        lastEmittedBytes = completed
        lastEmission = now
        emit(TransferProgress(completedBytes: completed, totalBytes: total,
            currentPath: source.map { String(cString: $0) }, phase: "copying",
            bytesPerSecond: Double(completed) / max(0.001, Date().timeIntervalSince(started))))
        return COPYFILE_CONTINUE
    }
}

enum NativeTransfer {
    static func copy(_ source: URL, to destination: URL,
                     progress: (TransferProgress) async -> Void) async throws {
        let cancellation = TransferCancellation()
        // Retain throttled samples: a fast copy can finish before the async consumer is scheduled.
        let stream = AsyncStream<TransferProgress>.makeStream()
        let worker = Task.detached {
            defer { stream.continuation.finish() }
            let manager = FileManager()
            func size(_ url: URL) throws -> Int64 {
                if cancellation.isCancelled { throw CancellationError() }
                let attributes = try manager.attributesOfItem(atPath: url.path)
                if attributes[.type] as? FileAttributeType == .typeDirectory {
                    return try manager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
                        .reduce(Int64(0)) { try $0 + size($1) }
                }
                return attributes[.type] as? FileAttributeType == .typeRegular ? (attributes[.size] as? NSNumber)?.int64Value ?? 0 : 0
            }
            stream.continuation.yield(TransferProgress(completedBytes: 0, currentPath: source.path))
            let total = try size(source)
            let context = CopyContext(cancellation, total: total) { stream.continuation.yield($0) }
            guard let state = copyfile_state_alloc() else { throw POSIXError(.ENOMEM) }
            defer { copyfile_state_free(state) }
            let pointer = Unmanaged.passUnretained(context).toOpaque()
            let callback: copyfile_callback_t = { what, stage, state, source, _, context in
                guard let context else { return COPYFILE_QUIT }
                return Unmanaged<CopyContext>.fromOpaque(context).takeUnretainedValue().callback(what, stage, state, source)
            }
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), pointer)
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(callback, to: UnsafeRawPointer.self))
            var bufferSize: size_t = 1_048_576
            copyfile_state_set(state, UInt32(COPYFILE_STATE_BSIZE), &bufferSize)
            stream.continuation.yield(TransferProgress(completedBytes: 0, totalBytes: total, currentPath: source.path, phase: "copying"))
            let result = copyfile(source.path, destination.path, state,
                copyfile_flags_t(COPYFILE_ALL | COPYFILE_RECURSIVE | COPYFILE_NOFOLLOW | COPYFILE_EXCL))
            if cancellation.isCancelled { throw CancellationError() }
            guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            stream.continuation.yield(TransferProgress(completedBytes: max(total, context.completed), totalBytes: total,
                                                     currentPath: source.path, phase: "copying"))
        }
        try await withTaskCancellationHandler {
            for await update in stream.stream {
                if Task.isCancelled { cancellation.cancel() }
                await progress(update)
            }
            try await worker.value
            try Task.checkCancellation()
        } onCancel: {
            cancellation.cancel()
        }
    }
}
