// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
final class HomePage: NSView, NSMenuDelegate {
    private weak var shell: BaseShellPage?
    private let viewModel = HomeViewModel()
    private let stack = NSStackView()
    private let backgroundMenu = NSMenu()
    private var subscription: AnyCancellable?
    private var refresh: Task<Void, Never>?

    init(_ arguments: BaseShellPage.NavigationArguments) {
        shell = arguments.associatedTabInstance
        super.init(frame: .zero)

        // macOS: WinUI ScrollViewer and widget ListView -> a vertically scrolling NSStackView.
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let document = DocumentView()
        document.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = document
        fill(with: scroll)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        document.fill(with: stack, insets: .init(top: 4, left: 16, bottom: 4, right: 16))
        stack.setContentHuggingPriority(.required, for: .vertical)
        NSLayoutConstraint.activate([
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        ])

        backgroundMenu.delegate = self
        scroll.menu = backgroundMenu
        document.menu = backgroundMenu
        stack.menu = backgroundMenu
        subscription = viewModel.settings.propertyChanged.sink { [weak self] key in self?.settingsChanged(key) }
        reconcileWidgets()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    deinit { refresh?.cancel() }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { reloadWidgets() }
        else { refresh?.cancel() }
    }

    func refreshWidgets() async {
        let widgets = stack.arrangedSubviews.compactMap { ($0 as? WidgetContainerItem)?.viewModel }
        await withTaskGroup(of: Void.self) { group in
            for widget in widgets {
                group.addTask { [widget] in
                    guard !Task.isCancelled else { return }
                    await widget.refreshWidgetAsync()
                }
            }
        }
    }

    private func reloadWidgets() {
        refresh?.cancel()
        refresh = Task { [weak self] in await self?.refreshWidgets() }
    }

    private func settingsChanged(_ key: String) {
        if WidgetContainerItem.Kind.allCases.contains(where: { $0.settingKeys.visibility == key }) {
            reconcileWidgets()
            if window != nil { reloadWidgets() }
        } else {
            for case let container as WidgetContainerItem in stack.arrangedSubviews where container.kind.settingKeys.expansion == key {
                container.updateExpansion()
            }
        }
    }

    private func reconcileWidgets() {
        guard let shell else { return }
        let visible = viewModel.widgetKinds
        let current = stack.arrangedSubviews.compactMap { $0 as? WidgetContainerItem }
        for item in current where !visible.contains(item.kind) {
            stack.removeArrangedSubview(item)
            item.removeFromSuperview()
        }
        let existing = Set(current.map(\.kind))
        for (index, kind) in visible.enumerated() where !existing.contains(kind) {
            let item = makeWidget(kind, shell: shell)
            item.menu = backgroundMenu
            stack.insertArrangedSubview(item, at: index)
            item.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    private func makeWidget(_ kind: WidgetContainerItem.Kind, shell: BaseShellPage) -> WidgetContainerItem {
        let settings = viewModel.settings
        switch kind {
        case .quickAccess:
            let model = QuickAccessWidgetViewModel(shell: shell)
            return WidgetContainerItem(kind: kind, settings: settings, widget: QuickAccessWidget(model), viewModel: model)
        case .drives:
            let model = DrivesWidgetViewModel(shell: shell)
            return WidgetContainerItem(kind: kind, settings: settings, widget: DrivesWidget(model), viewModel: model)
        case .networkLocations:
            let model = NetworkLocationsWidgetViewModel(shell: shell)
            let widget = NetworkLocationsWidget(model)
            return WidgetContainerItem(kind: kind, settings: settings, widget: widget, viewModel: model, options: widget.optionsButton)
        case .fileTags:
            let model = FileTagsWidgetViewModel(shell: shell)
            return WidgetContainerItem(kind: kind, settings: settings, widget: FileTagsWidget(model), viewModel: model)
        case .recentFiles:
            let model = RecentFilesWidgetViewModel(shell: shell)
            return WidgetContainerItem(kind: kind, settings: settings, widget: RecentFilesWidget(model), viewModel: model)
        }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        if let shell { shell.owner?.activate(shell) }
        menu.removeAllItems()
        let widgets = NSMenu()
        for kind in WidgetContainerItem.Kind.allCases {
            let item = widgets.addItem(withTitle: kind.title, action: #selector(toggleWidget(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = kind
            item.state = viewModel.settings[keyPath: kind.visibility] ? .on : .off
        }
        menu.addItem(withTitle: "Widgets".getLocalizedResource(), action: nil, keyEquivalent: "").submenu = widgets
        let commands = Ioc.default.getRequiredService(ICommandManager.self)
        let split = [CommandCodes.splitPaneVertically, .splitPaneHorizontally].filter { commands[$0].isExecutable }
        if !split.isEmpty || commands.closeActivePane.isExecutable { menu.addItem(.separator()) }
        if !split.isEmpty {
            let title = "SplitPane".getLocalizedResource()
            menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = App.commandMenu(split, title: title)
        }
        if commands.closeActivePane.isExecutable {
            let close = App.commandMenu([.closeActivePane])
            for item in close.items {
                close.removeItem(item)
                menu.addItem(item)
            }
        }
    }

    @objc private func toggleWidget(_ sender: NSMenuItem) {
        if let kind = sender.representedObject as? WidgetContainerItem.Kind { viewModel.toggleWidget(kind) }
    }

    private final class DocumentView: NSView {
        override var isFlipped: Bool { true }
    }
}
