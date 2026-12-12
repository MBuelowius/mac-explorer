// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct ToolbarItemSettingsEntry: Codable {
    var commandCode: String?
    var commandGroup: String?
    var showIcon: Bool
    var showLabel: Bool

    private enum CodingKeys: String, CodingKey {
        case commandCode = "CommandCode"
        case commandGroup = "CommandGroup"
        case showIcon = "ShowIcon"
        case showLabel = "ShowLabel"
    }

    init(commandCode: String? = nil, commandGroup: String? = nil, showIcon: Bool = true, showLabel: Bool = false) {
        self.commandCode = commandCode
        self.commandGroup = commandGroup
        self.showIcon = showIcon
        self.showLabel = showLabel
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        commandCode = try values.decodeIfPresent(String.self, forKey: .commandCode)
        commandGroup = try values.decodeIfPresent(String.self, forKey: .commandGroup)
        showIcon = try values.decodeIfPresent(Bool.self, forKey: .showIcon) ?? true
        showLabel = try values.decodeIfPresent(Bool.self, forKey: .showLabel) ?? false
    }
}
