// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine
import Observation

@MainActor
@Observable
final class MultiPanesContext: IMultiPanesContext {
    let activePaneChanging = PassthroughSubject<Void, Never>()
    let activePaneChanged = PassthroughSubject<Void, Never>()
    let shellPaneArrangementChanged = PassthroughSubject<Void, Never>()

    private weak var page: (any IShellPanesPage)?
    @ObservationIgnored private var pageChanges: AnyCancellable?
    private(set) weak var activePane: (any IShellPage)?
    private(set) weak var activePaneOrColumn: (any IShellPage)?
    private(set) var shellPaneArrangement: ShellPaneArrangement = .horizontal

    // macOS: ShellPanesPage static current-instance event -> shell supplies the current pane holder.
    func updatePage(_ page: (any IShellPanesPage)?) {
        pageChanges?.cancel()
        self.page = page
        pageChanges = page?.propertyChanged.sink { [weak self] _ in self?.updateContent() }
        updateContent()
    }

    private func updateContent() {
        let pane = page?.activePane
        let column = page?.activePaneOrColumn ?? pane
        let arrangement = page?.shellPaneArrangement ?? .horizontal
        let paneChanged = activePane !== pane || activePaneOrColumn !== column
        if paneChanged {
            activePaneChanging.send()
            activePane = pane
            activePaneOrColumn = column
        }
        if arrangement != shellPaneArrangement {
            shellPaneArrangement = arrangement
            shellPaneArrangementChanged.send()
        }
        if paneChanged { activePaneChanged.send() }
    }
}
