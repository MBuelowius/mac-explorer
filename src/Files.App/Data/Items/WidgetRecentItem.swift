// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

final class RecentItem: WidgetCardItem {
    let url: URL
    let name: String
    let lastUsed: Date

    init(url: URL, name: String, lastUsed: Date) {
        self.url = url
        self.name = name
        self.lastUsed = lastUsed
        super.init(path: url.path)
    }
}
