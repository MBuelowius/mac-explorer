// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

typealias JSONElement = Data

protocol IJsonSettingsSerializer {
    func serializeToJson<T: Encodable>(_ value: T) throws -> String
    func serializeToElement<T: Encodable>(_ value: T) throws -> JSONElement
    func deserializeFromJson<T: Decodable>(_ type: T.Type, _ json: String) throws -> T
    func deserializeFromElement<T: Decodable>(_ type: T.Type, _ element: JSONElement) throws -> T
}
