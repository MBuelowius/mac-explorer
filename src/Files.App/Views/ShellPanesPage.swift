// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
final class ShellPanesPage: NSView, IShellPanesPage, NSSplitViewDelegate {
    private final class PaneSplitView: NSSplitView {
        override var dividerThickness: CGFloat { 4 }
        override func drawDivider(in rect: NSRect) {}
        override var isFlipped: Bool { true }
    }

    private let splitView = PaneSplitView()
    private var panes: [ModernShellPage] = []
    private(set) var activePaneOrColumn: (any IShellPage)?
    private(set) var activePane: (any IShellPage)?
    private(set) var shellPaneArrangement: ShellPaneArrangement
    let propertyChanged = PassthroughSubject<String, Never>()
    weak var navigationToolbar: NavigationToolbar?

    var isLeftPaneActive: Bool { activePane === panes.first }
    var isRightPaneActive: Bool { isMultiPaneActive && activePane === panes.last }
    var isMultiPaneActive: Bool { panes.count > 1 }
    var isMultiPaneAvailable: Bool {
        (window?.frame.width ?? 1000) > 750
    }

    init(
        primary: ModernShellPage, secondary: ModernShellPage? = nil,
        arrangement: ShellPaneArrangement, selectedPane: Int = 0
    ) {
        shellPaneArrangement = arrangement == .none ? .horizontal : arrangement
        super.init(frame: .zero)
        // macOS: WinUI star-sized rows and columns with GridSplitter -> a native resizable split view.
        splitView.isVertical = shellPaneArrangement == .vertical
        splitView.delegate = self
        fill(with: splitView)
        addPane(primary)
        if let secondary { addPane(secondary) }
        activate(panes.indices.contains(selectedPane) ? panes[selectedPane] : primary)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private var wasMultiPaneAvailable: Bool?

    override func layout() {
        super.layout()
        let available = isMultiPaneAvailable
        if wasMultiPaneAvailable != available {
            wasMultiPaneAvailable = available
            propertyChanged.send("isMultiPaneAvailable")
        }
    }

    func openSecondaryPane(_ path: String, arrangement: ShellPaneArrangement) {
        guard isMultiPaneActive || isMultiPaneAvailable else { return }
        if isMultiPaneActive {
            panes[1].navigateToPath(path)
        } else {
            if arrangement != .none { arrangePanes(arrangement) }
            addPane(ModernShellPage(history: .init(ShellViewModel.location(for: path) ?? .home)))
            resetDividerPosition()
            publishPaneState()
        }
    }

    func openInOtherPane(_ path: String) {
        guard isMultiPaneActive else { return }
        let other = panes[isLeftPaneActive ? 1 : 0]
        other.navigateToPath(path)
        activate(other)
        focusActivePane()
    }

    func arrangePanes(_ arrangement: ShellPaneArrangement) {
        guard arrangement != .none, shellPaneArrangement != arrangement else { return }
        shellPaneArrangement = arrangement
        splitView.isVertical = arrangement == .vertical
        resetDividerPosition()
        propertyChanged.send("shellPaneArrangement")
        propertyChanged.send("isMultiPaneAvailable")
    }

    private func resetDividerPosition() {
        splitView.adjustSubviews()
        guard isMultiPaneActive else { return }
        let extent = splitView.isVertical ? splitView.bounds.width : splitView.bounds.height
        if extent >= 204 { splitView.setPosition((extent - splitView.dividerThickness) / 2, ofDividerAt: 0) }
    }

    func closeActivePane() {
        guard isMultiPaneActive else { return }
        removePane(at: isLeftPaneActive ? 0 : 1)
        focusActivePane()
    }

    func closeOtherPane() {
        guard isMultiPaneActive else { return }
        removePane(at: isLeftPaneActive ? 1 : 0)
    }

    func focusOtherPane() {
        guard isMultiPaneActive else { return }
        activate(panes[isLeftPaneActive ? 1 : 0])
        focusActivePane()
    }

    func focusActivePane() {
        guard let page = activePaneOrColumn as? BaseShellPage else { return }
        if let layout = page.itemDisplayFrame.subviews.first as? any IBaseLayoutPage {
            layout.focusItems()
        } else {
            page.window?.makeFirstResponder(page)
        }
    }

    func getPanes() -> [any IShellPage] { panes }

    func activate(_ page: BaseShellPage) {
        let pane = (page as? ColumnShellPage)?.parentShellPageInstance ?? page
        guard panes.contains(where: { $0 === pane }), activePaneOrColumn !== page else { return }
        activePane = pane
        activePaneOrColumn = page
        publishPaneState()
    }

    private func publishPaneState() {
        for pane in panes { pane.updateStatusBar() }
        for key in ["activePane", "activePaneOrColumn", "isMultiPaneActive", "isMultiPaneAvailable"] {
            propertyChanged.send(key)
        }
    }

    private func addPane(_ pane: ModernShellPage) {
        pane.owner = self
        panes.append(pane)
        splitView.addArrangedSubview(pane)
    }

    private func removePane(at index: Int) {
        let pane = panes.remove(at: index)
        pane.owner = nil
        splitView.removeArrangedSubview(pane)
        pane.removeFromSuperview()
        splitView.adjustSubviews()
        if activePane === pane { activate(panes[0]) } else { publishPaneState() }
    }

    func splitView(_ splitView: NSSplitView, constrainMinCoordinate proposedMinimumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        max(proposedMinimumPosition, 100)
    }

    func splitView(_ splitView: NSSplitView, constrainMaxCoordinate proposedMaximumPosition: CGFloat, ofSubviewAt dividerIndex: Int) -> CGFloat {
        let extent = splitView.isVertical ? splitView.bounds.width : splitView.bounds.height
        return min(proposedMaximumPosition, extent - splitView.dividerThickness - 100)
    }

    func duplicate() -> ShellPanesPage {
        ShellPanesPage(
            primary: panes[0].duplicate(), secondary: isMultiPaneActive ? panes[1].duplicate() : nil,
            arrangement: shellPaneArrangement, selectedPane: isRightPaneActive ? 1 : 0
        )
    }

    var session: TabBarItemParameter {
        .init(
            leftPane: panes[0].shellViewModel.location.path,
            rightPane: isMultiPaneActive ? panes[1].shellViewModel.location.path : nil,
            arrangement: shellPaneArrangement, activePane: isRightPaneActive ? 1 : 0
        )
    }
}
