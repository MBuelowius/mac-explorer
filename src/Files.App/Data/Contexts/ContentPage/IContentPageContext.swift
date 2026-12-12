// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
protocol IContentPageContext: AnyObject {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var canCreateItem: Bool { get }
    var shellPage: (any IShellPage)? { get }
    var pageType: ContentPageTypes { get }
    var pageLayoutType: LayoutTypes { get }
    var folder: ListedItem? { get }
    var hasItem: Bool { get }
    var hasSelection: Bool { get }
    var canRefresh: Bool { get }
    var selectedItem: ListedItem? { get }
    var selectedItems: [ListedItem] { get }
    var canGoBack: Bool { get }
    var canGoForward: Bool { get }
    var canNavigateToParent: Bool { get }
    var isMultiPaneAvailable: Bool { get }
    var isMultiPaneActive: Bool { get }
    var isGitRepository: Bool { get }
    var canExecuteGitAction: Bool { get }
    var solutionFilePath: String? { get }
}
