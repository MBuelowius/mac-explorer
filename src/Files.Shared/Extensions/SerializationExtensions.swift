// Copyright (c) Files Community
// Licensed under the MIT License.

public extension IAsyncSerializer {
    func serializeAsync<Value: Encodable>(_ data: Value?) async throws -> Serialized {
        try await serializeAsync(data, dataType: Value.self)
    }

    func deserializeAsync<Value: Decodable>(_ serialized: Serialized) async throws -> Value? {
        try await deserializeAsync(serialized, dataType: Value.self)
    }
}
