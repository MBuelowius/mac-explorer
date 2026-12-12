// Copyright (c) Files Community
// Licensed under the MIT License.

import Observation

@MainActor
@Observable
final class TabBarItem {
    var header: String?
    var path: String?

    init(header: String? = nil, path: String? = nil) {
        self.header = header
        self.path = path
    }
}
