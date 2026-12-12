// Copyright (c) Files Community
// Licensed under the MIT License.

import Observation

@MainActor
@Observable
final class TagViewModel {
    var name: String
    var color: String
    var uid: String

    init(name: String, color: String, uid: String) {
        self.name = name
        self.color = color
        self.uid = uid
    }
}
