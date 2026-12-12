// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

struct DefaultJsonSettingsSerializer: IJsonSettingsSerializer {
    func serializeToJson<T: Encodable>(_ value: T) throws -> String {
        String(decoding: try serializeToElement(value), as: UTF8.self)
    }

    // macOS: System.Text.Json source-generated type metadata -> Swift Codable conformances.
    func serializeToElement<T: Encodable>(_ value: T) throws -> JSONElement {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(value)
    }

    func deserializeFromJson<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try deserializeFromElement(type, Data(json.utf8))
    }

    func deserializeFromElement<T: Decodable>(_ type: T.Type, _ element: JSONElement) throws -> T {
        try JSONDecoder().decode(type, from: element)
    }

    func decodeObject(_ data: Data) throws -> [String: JSONElement] {
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try object.mapValues {
            try JSONSerialization.data(withJSONObject: $0, options: [.fragmentsAllowed, .sortedKeys, .withoutEscapingSlashes])
        }
    }

    func encodeObject(_ values: [String: JSONElement]) throws -> Data {
        let object = try values.mapValues { try JSONSerialization.jsonObject(with: $0, options: .fragmentsAllowed) }
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }
}
