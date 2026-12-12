// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine

@MainActor
protocol IMultiPanesContext: AnyObject {
    var activePaneChanging: PassthroughSubject<Void, Never> { get }
    var activePaneChanged: PassthroughSubject<Void, Never> { get }
    var shellPaneArrangementChanged: PassthroughSubject<Void, Never> { get }
    var activePane: (any IShellPage)? { get }
    var activePaneOrColumn: (any IShellPage)? { get }
    var shellPaneArrangement: ShellPaneArrangement { get }
    func updatePage(_ page: (any IShellPanesPage)?)
}
