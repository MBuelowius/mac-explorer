// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
final class ContentPageContext: IContentPageContext {
    let propertyChanged = PassthroughSubject<String, Never>()
    private let context: any IMultiPanesContext
    private unowned let ioc: Ioc
    private var paneChanges: AnyCancellable?
    private var contentChanges: AnyCancellable?
    private var holderChanges: AnyCancellable?
    private var activePaneChanges: AnyCancellable?
    private var gitChanges: AnyCancellable?
    var shellPage: (any IShellPage)? { context.activePaneOrColumn }
    var pageType: ContentPageTypes { shellPage?.pageType ?? .none }
    var pageLayoutType: LayoutTypes { shellPage?.pageLayoutType ?? .details }
    var folder: ListedItem? { shellPage?.folder }
    var hasItem: Bool { shellPage?.hasItem == true }
    var hasSelection: Bool { !selectedItems.isEmpty }
    var canRefresh: Bool { shellPage?.canRefresh == true }
    var selectedItem: ListedItem? { selectedItems.count == 1 ? selectedItems.first : nil }
    var selectedItems: [ListedItem] { shellPage?.selectedItems ?? [] }
    var canGoBack: Bool { shellPage?.canNavigateBackward == true }
    var canGoForward: Bool { shellPage?.canNavigateForward == true }
    var canNavigateToParent: Bool { shellPage?.canNavigateToParent == true }
    var isMultiPaneAvailable: Bool { shellPage?.paneHolder?.isMultiPaneAvailable == true }
    var isMultiPaneActive: Bool { shellPage?.paneHolder?.isMultiPaneActive == true }
    var isGitRepository: Bool { shellPage?.isGitRepository == true }
    var canExecuteGitAction: Bool { isGitRepository && ioc.getService(GitHelpers.self)?.isExecutingGitAction != true }
    var solutionFilePath: String? { shellPage?.solutionFilePath }

    var canCreateItem: Bool {
        switch pageType {
        case .none, .home, .recycleBin, .zipFolder, .searchResults, .mtpDevice, .releaseNotes, .settings:
            false
        default:
            true
        }
    }

    init(context: any IMultiPanesContext, ioc: Ioc = .default) {
        self.context = context
        self.ioc = ioc
        activePaneChanges = context.activePaneChanged.sink { [weak self] in self?.observePane() }
        observePane()
    }

    private func observePane() {
        paneChanges = shellPage?.propertyChanged.sink { [weak self] name in
            self?.propertyChanged.send(name)
        }
        contentChanges = shellPage?.contentChanged.sink { [weak self] in self?.propertyChanged.send("") }
        holderChanges = shellPage?.paneHolder?.propertyChanged.sink { [weak self] name in
            self?.propertyChanged.send(name)
        }
        gitChanges = ioc.getService(GitHelpers.self)?.isExecutingGitActionChanged.sink { [weak self] in
            self?.propertyChanged.send("canExecuteGitAction")
        }
        propertyChanged.send("")
    }
}
