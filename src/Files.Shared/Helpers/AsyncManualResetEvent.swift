// Copyright (c) Files Community
// Licensed under the MIT License.

public actor AsyncManualResetEvent {
    private var isSet = false
    private var nextWaiter = 0
    private var waiters: [Int: CheckedContinuation<Bool, any Error>] = [:]

    public init() {}

    public func waitAsync() async throws {
        _ = try await wait(until: nil)
    }

    public func waitAsync(_ timeout: Duration) async throws -> Bool {
        try await wait(until: timeout)
    }

    public func set() {
        isSet = true
        let pending = waiters.values
        waiters.removeAll()
        for waiter in pending { waiter.resume(returning: true) }
    }

    public func reset() {
        isSet = false
    }

    private func wait(until timeout: Duration?) async throws -> Bool {
        try Task.checkCancellation()
        if isSet { return true }

        let id = nextWaiter
        nextWaiter += 1
        let timer = timeout.map { duration in
            Task {
                if (try? await Task.sleep(for: duration)) != nil {
                    waiters.removeValue(forKey: id)?.resume(returning: false)
                }
            }
        }
        defer { timer?.cancel() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { waiters[id] = $0 }
        } onCancel: {
            Task { await self.cancel(id) }
        }
    }

    private func cancel(_ id: Int) {
        waiters.removeValue(forKey: id)?.resume(throwing: CancellationError())
    }
}
