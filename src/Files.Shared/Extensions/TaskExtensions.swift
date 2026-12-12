// Copyright (c) Files Community
// Licensed under the MIT License.

public extension Task {
    func withTimeoutAsync(_ timeout: Duration, defaultValue: Success? = nil) async throws -> Success? {
        let (results, continuation) = AsyncStream<Result<Success, Failure>?>.makeStream(bufferingPolicy: .bufferingOldest(1))
        let completion = Task<Void, Never> {
            continuation.yield(await self.result)
        }
        let expiration = Task<Void, Never> {
            if (try? await Task<Never, Never>.sleep(for: timeout)) != nil {
                continuation.yield(nil)
            }
        }
        defer {
            continuation.finish()
            completion.cancel()
            expiration.cancel()
        }

        var iterator = results.makeAsyncIterator()
        guard let result = await iterator.next() ?? nil else { return defaultValue }
        return try result.get()
    }

    func andThen<Output>(_ mapping: (Success) async throws -> Output) async throws -> Output {
        try await mapping(value)
    }
}

public extension Task where Success == Void {
    func withTimeoutAsync(_ timeout: Duration) async throws {
        _ = try await withTimeoutAsync(timeout, defaultValue: nil)
    }
}
