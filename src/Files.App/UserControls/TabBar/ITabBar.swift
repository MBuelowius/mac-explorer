// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
protocol ITabBar: AnyObject {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var items: [TabBarItem] { get }
    var currentTabIndex: Int? { get }
    var selectedTabIndex: Int? { get }
    var areReleaseNotesAvailable: Bool { get }
    var hasClosedTabs: Bool { get }
    func selectTab(at index: Int) async
    @discardableResult
    func addNewTab(_ path: String?, select: Bool) async -> (any IShellPage)?
    func duplicateTab(at index: Int) async
    func reopenClosedTabAsync() async
    func closeTab(_ tabItem: TabBarItem)
}
