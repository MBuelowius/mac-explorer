// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

struct TabBarItemParameter: Codable {
    let leftPane: String
    let rightPane: String?
    let arrangement: ShellPaneArrangement
    let activePane: Int

    private enum CodingKeys: String, CodingKey {
        case leftPane = "LeftPaneNavPathParam"
        case rightPane = "RightPaneNavPathParam"
        case arrangement = "ShellPaneArrangement"
        case activePane = "ActivePane"
    }

    private struct Serialized: Codable {
        let initialPageType: String
        let navigationParameter: TabBarItemParameter

        enum CodingKeys: String, CodingKey {
            case initialPageType = "InitialPageType"
            case navigationParameter = "NavigationParameter"
        }
    }

    func serialize() -> String? {
        let payload = Serialized(initialPageType: "Files.App.Views.ShellPanesPage", navigationParameter: self)
        return (try? JSONEncoder().encode(payload)).map { String(decoding: $0, as: UTF8.self) }
    }

    static func deserialize(_ value: String) -> Self? {
        if !value.hasPrefix("{") {
            return value.isEmpty ? nil : .init(leftPane: value, rightPane: nil, arrangement: .horizontal, activePane: 0)
        }
        let data = Data(value.utf8)
        if let decoded = try? JSONDecoder().decode(Serialized.self, from: data) { return decoded.navigationParameter }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        if let path = object["NavigationParameter"] as? String { return deserialize(path) }
        guard let arguments = object["NavigationParameter"] as? [String: Any] else { return nil }
        let left = arguments["LeftPane"] as? [String: Any]
        let right = arguments["RightPane"] as? [String: Any]
        return .init(
            leftPane: (arguments["LeftPaneNavPathParam"] as? String) ?? (left?["NavPath"] as? String) ?? "Home",
            rightPane: (arguments["RightPaneNavPathParam"] as? String) ?? (right?["NavPath"] as? String),
            arrangement: (arguments["ShellPaneArrangement"] as? Int).flatMap(ShellPaneArrangement.init(rawValue:)) ?? .horizontal,
            activePane: arguments["ActivePane"] as? Int ?? 0
        )
    }
}
