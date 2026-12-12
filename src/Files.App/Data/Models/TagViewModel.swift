// Copyright (c) Files Community
// Licensed under the MIT License.

import Observation

@Observable
final class TagViewModel: Codable {
    var name: String?
    var color: String
    var uid: String?

    private enum CodingKeys: String, CodingKey {
        case name = "TagName"
        case color = "ColorString"
        case uid = "Uid"
    }

    init(name: String?, color: String, uid: String?) {
        self.name = name
        self.color = color
        self.uid = uid
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decodeIfPresent(String.self, forKey: .name)
        color = try values.decodeIfPresent(String.self, forKey: .color) ?? "#9EA3A1"
        uid = try values.decodeIfPresent(String.self, forKey: .uid)
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(name, forKey: .name)
        try values.encode(color, forKey: .color)
        try values.encode(uid, forKey: .uid)
    }
}
