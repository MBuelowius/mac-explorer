// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class ColumnShellPage: BaseShellPage {
    weak var parentShellPageInstance: BaseShellPage?

    init(path: String, parentShellPageInstance: BaseShellPage) {
        self.parentShellPageInstance = parentShellPageInstance
        super.init(history: .init(ShellViewModel.location(for: path) ?? .home))
        owner = parentShellPageInstance.owner
        fill(with: itemDisplayFrame)
        navigateContentFrame()
    }

    override var layoutType: LayoutTypes {
        get { parentShellPageInstance?.layoutType ?? .columns }
        set { parentShellPageInstance?.layoutType = newValue }
    }

    override var canNavigateBackward: Bool { parentShellPageInstance?.canNavigateBackward == true }
    override var canNavigateForward: Bool { parentShellPageInstance?.canNavigateForward == true }
    override func backClick() { parentShellPageInstance?.backClick() }
    override func forwardClick() { parentShellPageInstance?.forwardClick() }
    override func upClick() { parentShellPageInstance?.upClick() }
    override func focusFilterHeader() { parentShellPageInstance?.focusFilterHeader() }
    override func submitSearch(_ query: String) { parentShellPageInstance?.submitSearch(query) }
    override func navigateToPath(_ path: String) {
        if let url = URL.navigationURL(path, relativeTo: workingDirectory) {
            parentShellPageInstance?.navigateToPath(url.path)
        }
    }

    override func navigateHome() { parentShellPageInstance?.navigateHome() }
    override func navigateToReleaseNotes() { parentShellPageInstance?.navigateToReleaseNotes() }
    override func navigateToSettings(_ selectItem: String?) { parentShellPageInstance?.navigateToSettings(selectItem) }
}
