// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct ActionWithParameterItem: Codable {
    var commandCode: String
    var commandParameter: String
    var keyBinding: String

    private enum CodingKeys: String, CodingKey {
        case commandCode = "CommandCode"
        case commandParameter = "CommandParameter"
        case keyBinding = "KeyBinding"
    }

    init(commandCode: String, keyBinding: String, commandParameter: String? = nil) {
        self.commandCode = commandCode
        self.keyBinding = keyBinding
        self.commandParameter = commandParameter ?? ""
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        commandCode = try values.decode(String.self, forKey: .commandCode)
        keyBinding = try values.decodeIfPresent(String.self, forKey: .keyBinding) ?? ""
        commandParameter = try values.decodeIfPresent(String.self, forKey: .commandParameter) ?? ""
    }
}
