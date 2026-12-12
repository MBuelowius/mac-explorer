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

    override func navigateHome() { parentShellPageInstance?.navigateHome() }
    override func navigateToReleaseNotes() { parentShellPageInstance?.navigateToReleaseNotes() }
    override func navigateToSettings(_ selectItem: String?) { parentShellPageInstance?.navigateToSettings(selectItem) }
}
