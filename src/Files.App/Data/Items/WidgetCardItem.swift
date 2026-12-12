// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Observation

@MainActor
@Observable
class WidgetCardItem {
    var path: String?
    var item: Any?

    init(path: String? = nil, item: Any? = nil) {
        self.path = path
        self.item = item
    }
}
