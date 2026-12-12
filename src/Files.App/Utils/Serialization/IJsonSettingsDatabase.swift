// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IJsonSettingsDatabase: AnyObject {
    func getValue<Value: Codable>(_ key: String, defaultValue: () -> Value) -> Value
    @discardableResult func setValue<Value: Encodable>(_ key: String, _ newValue: Value) -> Bool
    @discardableResult func removeKey(_ key: String) -> Bool
    @discardableResult func flushSettings() -> Bool
    @discardableResult func importSettings(_ values: [String: JSONElement]) -> Bool
    func exportSettings() -> [String: JSONElement]
    @discardableResult func update(_ change: (inout [String: JSONElement]) throws -> Void) -> Bool
}
