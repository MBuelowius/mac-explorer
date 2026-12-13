// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine

@MainActor
protocol IWindowsRecentItemsService: AnyObject {
    var recentFiles: [RecentItem] { get }
    var recentFilesChanged: PassthroughSubject<Void, Never> { get }
    func updateRecentFiles()
    func remove(_ item: RecentItem)
    func clear()
}
