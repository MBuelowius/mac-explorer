// Copyright (c) Files Community
// Licensed under the MIT License.

public protocol IAsyncSerializer<Serialized> {
    associatedtype Serialized

    func serializeAsync<Value: Encodable>(_ data: Value?, dataType: Value.Type) async throws -> Serialized
    func deserializeAsync<Value: Decodable>(_ serialized: Serialized, dataType: Value.Type) async throws -> Value?
}
