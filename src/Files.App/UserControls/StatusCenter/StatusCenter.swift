// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls

// macOS: the WinUI flyout content with its ListView of cards (StatusCenterStyles.xaml) -> an AppKit view hosted in an
// NSPopover. Cards keep upstream's layout: state icon, header, clear or expand button, progress bar or speed graph,
// footer text and a More options menu with Cancel.
@MainActor
final class StatusCenter: NSView {
    let viewModel: StatusCenterViewModel
    private let list = NSStackView()
    private let scrollView = NSScrollView()
    private let noItemsMessage = NSTextField(labelWithString: "NoFileOperations".getLocalizedResource())
    private let clearAll = NSButton(title: "ClearCompleted".getLocalizedResource(), target: nil, action: nil)
    private var cards: [ObjectIdentifier: StatusCenterItemView] = [:]
    private var changes: AnyCancellable?
    private var heightConstraint: NSLayoutConstraint!

    init(viewModel: StatusCenterViewModel) {
        self.viewModel = viewModel
        super.init(frame: NSRect(x: 0, y: 0, width: 400, height: 120))
        setAccessibilityLabel("StatusCenter".getLocalizedResource())

        let title = NSTextField(labelWithString: "StatusCenter".getLocalizedResource())
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        clearAll.bezelStyle = .accessoryBarAction
        clearAll.controlSize = .small
        clearAll.target = self
        clearAll.action = #selector(closeAllItems)
        let header = NSStackView(views: [title, NSView(), clearAll])

        list.orientation = .vertical
        list.alignment = .width
        list.spacing = 4
        list.edgeInsets = NSEdgeInsets(top: 0, left: 8, bottom: 8, right: 8)
        let document = FlippedView()
        document.addSubview(list)
        list.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = document
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        document.translatesAutoresizingMaskIntoConstraints = false
        noItemsMessage.textColor = .secondaryLabelColor
        noItemsMessage.alignment = .center

        for view in [header, scrollView, noItemsMessage] {
            addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        heightConstraint = heightAnchor.constraint(equalToConstant: 120)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 400), heightConstraint,
            header.topAnchor.constraint(equalTo: topAnchor, constant: 10),
            header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            scrollView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            document.topAnchor.constraint(equalTo: scrollView.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scrollView.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scrollView.contentView.trailingAnchor),
            list.topAnchor.constraint(equalTo: document.topAnchor),
            list.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: document.trailingAnchor),
            list.bottomAnchor.constraint(equalTo: document.bottomAnchor),
            noItemsMessage.centerXAnchor.constraint(equalTo: scrollView.centerXAnchor),
            noItemsMessage.centerYAnchor.constraint(equalTo: scrollView.centerYAnchor)
        ])
        changes = viewModel.changed.sink { [weak self] in self?.reload() }
        reload()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func reload() {
        let items = viewModel.statusCenterItems
        let ids = Set(items.map(ObjectIdentifier.init))
        for (id, card) in cards where !ids.contains(id) {
            card.removeFromSuperview()
            cards[id] = nil
        }
        for (index, item) in items.enumerated() {
            let card = cards[ObjectIdentifier(item)] ?? {
                let card = StatusCenterItemView(item: item) { [weak self] in self?.viewModel.removeItem(item) }
                cards[ObjectIdentifier(item)] = card
                return card
            }()
            if list.arrangedSubviews.firstIndex(of: card) != index {
                card.removeFromSuperview()
                list.insertArrangedSubview(card, at: index)
            }
            card.update()
        }
        noItemsMessage.isHidden = !items.isEmpty
        clearAll.isEnabled = items.contains { !$0.isInProgress }
        list.layoutSubtreeIfNeeded()
        // MinHeight 120, MaxHeight 500 as upstream's flyout content.
        heightConstraint.constant = min(max(list.fittingSize.height + 40, 120), 500)
    }

    @objc private func closeAllItems() {
        viewModel.removeAllCompletedItems()
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
private final class StatusCenterItemView: NSView {
    private let item: StatusCenterItem
    private let remove: () -> Void
    private let icon = NSImageView()
    private let iconBackground = NSView()
    private let headerText = NSTextField(wrappingLabelWithString: "")
    private let closeButton = NSButton()
    private let expandButton = NSButton()
    private let progressBar = NSProgressIndicator()
    private let graph = SpeedGraph()
    private let speedCaption = NSTextField(labelWithString: "SpeedWithColon".getLocalizedResource())
    private let speedText = NSTextField(labelWithString: "")
    private let footer = NSTextField(labelWithString: "")
    private let nameText = NSTextField(labelWithString: "")
    private let moreButton = NSButton()
    private let progressPanel = NSStackView()

    init(item: StatusCenterItem, remove: @escaping () -> Void) {
        self.item = item
        self.remove = remove
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 8

        iconBackground.wantsLayer = true
        iconBackground.layer?.cornerRadius = 16
        iconBackground.addSubview(icon)
        icon.translatesAutoresizingMaskIntoConstraints = false
        headerText.font = .systemFont(ofSize: NSFont.systemFontSize)
        headerText.maximumNumberOfLines = 2
        headerText.lineBreakMode = .byTruncatingTail
        headerText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        configure(closeButton, symbol: "xmark", label: "Clear", action: #selector(closeItem))
        configure(expandButton, symbol: "chevron.down", label: "", action: #selector(toggleExpanded))
        configure(moreButton, symbol: "ellipsis", label: "MoreOptions", action: #selector(showMoreOptions))
        let headerRow = NSStackView(views: [iconBackground, headerText, closeButton, expandButton])
        headerRow.alignment = .centerY
        headerRow.spacing = 8

        progressBar.style = .bar
        progressBar.minValue = 0
        progressBar.maxValue = 100
        progressBar.controlSize = .small
        speedCaption.font = .systemFont(ofSize: 10)
        speedCaption.textColor = .secondaryLabelColor
        speedText.font = .systemFont(ofSize: 13, weight: .semibold)
        let speed = NSStackView(views: [speedCaption, speedText])
        speed.orientation = .vertical
        speed.alignment = .leading
        speed.spacing = 0
        graph.addSubview(speed)
        speed.translatesAutoresizingMaskIntoConstraints = false
        for field in [footer, nameText] {
            field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            field.textColor = .secondaryLabelColor
            field.lineBreakMode = .byTruncatingMiddle
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let footerRow = NSStackView(views: [NSStackView(views: [nameText, footer]), moreButton])
        (footerRow.arrangedSubviews[0] as? NSStackView)?.orientation = .vertical
        (footerRow.arrangedSubviews[0] as? NSStackView)?.alignment = .leading
        (footerRow.arrangedSubviews[0] as? NSStackView)?.spacing = 2
        footerRow.alignment = .centerY
        progressPanel.orientation = .vertical
        progressPanel.alignment = .width
        progressPanel.spacing = 6
        progressPanel.addArrangedSubview(progressBar)
        progressPanel.addArrangedSubview(graph)
        progressPanel.addArrangedSubview(footerRow)

        let content = NSStackView(views: [headerRow, progressPanel])
        content.orientation = .vertical
        content.alignment = .width
        content.spacing = 6
        content.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)
        addSubview(content)
        content.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor), content.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor), content.trailingAnchor.constraint(equalTo: trailingAnchor),
            iconBackground.widthAnchor.constraint(equalToConstant: 32), iconBackground.heightAnchor.constraint(equalToConstant: 32),
            icon.centerXAnchor.constraint(equalTo: iconBackground.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: iconBackground.centerYAnchor),
            graph.heightAnchor.constraint(equalToConstant: 88),
            speed.topAnchor.constraint(equalTo: graph.topAnchor, constant: 4),
            speed.leadingAnchor.constraint(equalTo: graph.leadingAnchor, constant: 8)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func configure(_ button: NSButton, symbol: String, label: String, action: Selector) {
        let text = label.isEmpty ? "" : label.getLocalizedResource()
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: text)
        button.bezelStyle = .accessoryBarAction
        button.isBordered = false
        button.toolTip = text.isEmpty ? nil : text
        button.target = self
        button.action = action
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
    }

    // Severity colours as upstream's StatusCenterStateToBrushConverter: attention, success, critical and neutral.
    private var stateColor: NSColor {
        switch item.itemKind {
        case .inProgress: .controlAccentColor
        case .successful: .systemGreen
        case .error: .systemRed
        case .canceled: .secondaryLabelColor
        }
    }

    // macOS: upstream's Fluent path icons per StatusCenterItemIconKind -> SF Symbols with the same meaning.
    private var symbolName: String {
        switch item.itemIconKind {
        case .copy: "doc.on.doc"
        case .move: "arrow.right.doc.on.clipboard"
        case .delete, .recycle: "trash"
        case .extract, .compress: "doc.zipper"
        case .successful: "checkmark"
        case .error: "exclamationmark"
        case .git: "arrow.triangle.branch"
        case .installFont: "textformat"
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        update()
    }

    func update() {
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = NSColor.quaternarySystemFill.cgColor }
        icon.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil)
        icon.contentTintColor = item.itemKind == .successful || item.itemKind == .error ? .white : stateColor
        effectiveAppearance.performAsCurrentDrawingAppearance {
            iconBackground.layer?.backgroundColor = (item.itemKind == .successful || item.itemKind == .error
                ? stateColor : stateColor.withAlphaComponent(0.1)).cgColor
        }
        headerText.stringValue = item.header ?? ""
        headerText.toolTip = item.headerTooltip
        closeButton.isHidden = item.isInProgress
        expandButton.isHidden = !item.isSpeedAndProgressAvailable
        expandButton.image = NSImage(systemSymbolName: item.isExpanded ? "chevron.up" : "chevron.down", accessibilityDescription: nil)
        progressPanel.isHidden = !item.isInProgress
        progressBar.isIndeterminate = item.isIndeterminateProgress
        if item.isIndeterminateProgress { progressBar.startAnimation(nil) } else { progressBar.stopAnimation(nil) }
        progressBar.doubleValue = Double(item.progressPercentage)
        progressBar.isHidden = item.isExpanded
        graph.isHidden = !item.isExpanded
        graph.points = item.speedGraphValues
        speedText.stringValue = item.speedText ?? ""
        footer.stringValue = item.message ?? ""
        footer.isHidden = item.isIndeterminateProgress && item.operation != .git
        nameText.stringValue = "\("NameWithColon".getLocalizedResource()) \(item.currentProcessingItemName ?? "")"
        nameText.isHidden = !item.isExpanded
        moreButton.isHidden = !item.isCancelable
    }

    @objc private func closeItem() { remove() }

    @objc private func toggleExpanded() {
        item.isExpanded.toggle()
        item.viewModel?.notifyChanges()
    }

    @objc private func showMoreOptions(_ sender: NSButton) {
        let menu = NSMenu()
        let cancel = menu.addItem(withTitle: "Cancel".getLocalizedResource(), action: #selector(cancelItem), keyEquivalent: "")
        cancel.target = self
        cancel.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: sender.bounds.maxY), in: sender)
    }

    @objc private func cancelItem() { item.executeCancelCommand() }
}

// Upstream's ShowStatusCenterButton in NavigationToolbar.xaml with its progress ring, InfoBadge, flyout and teaching tip,
// kept in this file so the toolbar only places it.
// macOS: Flyout -> NSPopover; ProgressRing -> a determinate spinning NSProgressIndicator; TeachingTip -> a popover.
@MainActor
final class ShowStatusCenterButton: NSObject, NSPopoverDelegate {
    let button = ToolbarButton(label: "StatusCenter".getLocalizedResource(), themedIcon: "StatusCenter")
    private let viewModel: StatusCenterViewModel
    private let appearance = Ioc.default.getRequiredService(IAppearanceSettingsService.self)
    private let appSettings = Ioc.default.getRequiredService(IAppSettingsService.self)
    private let ring = NSProgressIndicator()
    private let badge = NSTextField(labelWithString: "")
    private let badgeIcon = NSImageView()
    private var changes: Set<AnyCancellable> = []
    private var popover: NSPopover?

    init(viewModel: StatusCenterViewModel) {
        self.viewModel = viewModel
        super.init()
        button.setAccessibilityLabel("StatusCenter".getLocalizedResource())
        ring.style = .spinning
        ring.isIndeterminate = false
        ring.controlSize = .small
        ring.minValue = 0
        ring.maxValue = 100
        ring.setAccessibilityLabel("StatusCenterProgressRing".getLocalizedResource())
        badge.font = .systemFont(ofSize: 9, weight: .semibold)
        badge.alignment = .center
        badge.textColor = .white
        badge.wantsLayer = true
        badge.layer?.cornerRadius = 6
        for view in [ring, badge, badgeIcon] {
            button.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            ring.centerXAnchor.constraint(equalTo: button.centerXAnchor), ring.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            badge.centerXAnchor.constraint(equalTo: button.centerXAnchor), badge.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            badge.heightAnchor.constraint(equalToConstant: 12), badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 12),
            badgeIcon.centerXAnchor.constraint(equalTo: button.centerXAnchor),
            badgeIcon.centerYAnchor.constraint(equalTo: button.centerYAnchor)
        ])
        button.click = { [weak self] in self?.showFlyout() }
        viewModel.changed.sink { [weak self] in self?.update() }.store(in: &changes)
        appearance.propertyChanged.sink { [weak self] _ in self?.update() }.store(in: &changes)
        viewModel.newItemAdded.first().sink { [weak self] _ in self?.showTeachingTipOnce() }.store(in: &changes)
        update()
    }

    private func update() {
        button.isHidden = !(appearance.statusCenterVisibility == .always
            || appearance.statusCenterVisibility == .duringOngoingFileOperations && viewModel.hasAnyItem)
        let state = viewModel.infoBadgeState
        let showRing = viewModel.showProgressRing
        // TasksSuccess, TasksOngoing, TasksFailure and TasksCompletionWithFailure visual states.
        button.themedIcon = showRing ? nil : "StatusCenter"
        ring.isHidden = !showRing
        ring.doubleValue = Double(state == 1 || state == 2 ? viewModel.averageOperationProgressValue : 100)
        // InfoBadge shows the in-progress count, otherwise the success or critical icon style.
        badge.isHidden = !showRing || viewModel.infoBadgeValue < 0
        badge.stringValue = "\(viewModel.infoBadgeValue)"
        badge.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        badgeIcon.isHidden = !showRing || viewModel.infoBadgeValue >= 0
        badgeIcon.image = NSImage(systemSymbolName: state == 3 ? "exclamationmark.circle.fill" : "checkmark.circle.fill",
                                  accessibilityDescription: nil)
        badgeIcon.contentTintColor = state == 3 ? .systemRed : .systemGreen
    }

    func showFlyout(fallbackAnchor: NSView? = nil) {
        guard popover?.isShown != true else { return }
        guard let anchor = button.isHiddenOrHasHiddenAncestor ? fallbackAnchor : button, anchor.window != nil else { return }
        let rect = anchor === button ? anchor.bounds : NSRect(x: anchor.bounds.maxX - 36, y: 0, width: 36, height: anchor.bounds.height)
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSViewController()
        popover.contentViewController?.view = StatusCenter(viewModel: viewModel)
        popover.show(relativeTo: rect, of: anchor, preferredEdge: anchor.isFlipped ? .maxY : .minY)
        self.popover = popover
        viewModel.onStatusCenterFlyoutOpened()
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
    }

    // Displays a teaching tip the first time a card is posted.
    private func showTeachingTipOnce() {
        guard appSettings.showStatusCenterTeachingTip, button.window != nil, !button.isHidden else { return }
        appSettings.showStatusCenterTeachingTip = false
        let title = NSTextField(labelWithString: "OngoingTasksTeachingTip.Title".getLocalizedResource())
        title.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        let subtitle = NSTextField(wrappingLabelWithString: "OngoingTasksTeachingTip.Subtitle".getLocalizedResource())
        let stack = NSStackView(views: [title, subtitle])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        stack.widthAnchor.constraint(equalToConstant: 260).isActive = true
        let tip = NSPopover()
        tip.behavior = .transient
        tip.contentViewController = NSViewController()
        tip.contentViewController?.view = stack
        tip.show(relativeTo: button.bounds, of: button, preferredEdge: button.isFlipped ? .maxY : .minY)
    }
}
