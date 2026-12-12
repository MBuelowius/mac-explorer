// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
protocol IDisplayPageContext: AnyObject {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var isLayoutAdaptiveEnabled: Bool { get }
    func updateOpenTabsPreferences()
    var layoutType: LayoutTypes { get set }
    var displayedLayoutType: LayoutTypes { get }
    var sortOption: SortOption { get set }
    var sortDirection: SortDirection { get set }
    var groupOption: GroupOption { get set }
    var groupDirection: SortDirection { get set }
    var groupByDateUnit: GroupByDateUnit { get set }
    var sortDirectoriesAlongsideFiles: Bool { get set }
    var sortFilesFirst: Bool { get set }
}
