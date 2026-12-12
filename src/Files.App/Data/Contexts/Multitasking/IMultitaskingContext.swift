// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
protocol IMultitaskingContext: AnyObject {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var control: (any ITabBar)? { get set }
    var tabCount: Int { get }
    var currentTabItem: TabBarItem? { get }
    var currentTabIndex: Int? { get }
    var selectedTabItem: TabBarItem? { get }
    var selectedTabIndex: Int? { get }
}
