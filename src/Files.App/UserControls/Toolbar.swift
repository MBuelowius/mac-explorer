// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls

@MainActor
final class Toolbar: NSView {
    private let control = FilesAppControls.Toolbar(
        accessibilityLabel: "Toolbar".getLocalizedResource(), overflowLabel: "MoreOptions".getLocalizedResource()
    )
    private let viewModel = ToolbarViewModel()
    private let commands = Ioc.default.getRequiredService(ICommandManager.self)
    private weak var pane: BaseShellPage?
    private var commandChanges: AnyCancellable?
    private var resourceChanges: AnyCancellable?

    init() {
        super.init(frame: .zero)
        // macOS: the command bar keeps its own row but drops upstream's card fill and stroke, which an AppKit window
        // doesn't draw around a toolbar; a toolbar colour the user picked in Settings still fills it. The 32 pt small
        // size replaces WinUI's 40 pt medium row height.
        let resources = Ioc.default.getRequiredService(IResourcesService.self)
        control.backgroundBrush = resources.customColor(for: "App.Theme.Toolbar.BackgroundBrush")
        resourceChanges = resources.resourcesChanged.sink { [weak self] in
            self?.control.backgroundBrush = resources.customColor(for: "App.Theme.Toolbar.BackgroundBrush")
        }
        control.toolbarSize = .small
        fill(with: control)
        // macOS: WinUI Toolbar customization flyout -> a native context menu.
        menu = App.commandMenu([.customizeToolbar])
        commandChanges = commands.propertyChanged.sink { [weak self] in self?.updateItems() }
        updateItems()
        setContentHuggingPriority(.init(751), for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override var intrinsicContentSize: NSSize { control.intrinsicContentSize }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateItems()
    }

    func bind(_ pane: BaseShellPage?) {
        self.pane = pane
        updateItems()
    }

    private func updateItems() {
        control.items = viewModel.items(for: pane, in: window)
    }
}
