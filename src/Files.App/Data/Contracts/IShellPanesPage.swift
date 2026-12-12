// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine

@MainActor
protocol IShellPanesPage: AnyObject {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var isLeftPaneActive: Bool { get }
    var isRightPaneActive: Bool { get }
    var isMultiPaneActive: Bool { get }
    var isMultiPaneAvailable: Bool { get }
    var shellPaneArrangement: ShellPaneArrangement { get }
    var activePane: (any IShellPage)? { get }
    var activePaneOrColumn: (any IShellPage)? { get }

    func openSecondaryPane(_ path: String, arrangement: ShellPaneArrangement)
    func openInOtherPane(_ path: String)
    func arrangePanes(_ arrangement: ShellPaneArrangement)
    func closeActivePane()
    func closeOtherPane()
    func focusOtherPane()
    func focusActivePane()
    func getPanes() -> [any IShellPage]
}
