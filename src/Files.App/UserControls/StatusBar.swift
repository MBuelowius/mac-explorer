// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesAppControls

final class StatusBar: NSView {
    private let directoryItemCount = NSTextField(labelWithString: "")
    private let selectedItemsCountString = NSTextField(labelWithString: "")
    private let itemSize = NSTextField(labelWithString: "")
    private let selectedItemsCountDivider = NSBox()
    private let itemSizeDivider = NSBox()
    private let gitNetworkActions = ToolbarButton(themedIcon: "App.ThemedIcons.Git")
    private let branchNameDivider = NSBox()
    private let gitBranch = ToolbarButton(themedIcon: "App.ThemedIcons.Git.Branch")
    private let branchesFlyout = NSPopover()
    private let openInIDE = ToolbarButton()
    private let devToolsSettings = Ioc.default.getRequiredService(IDevToolsSettingsService.self)
    private var devToolsChanges: AnyCancellable?
    private weak var page: BaseShellPage?

    init() {
        super.init(frame: .zero)

        let infoTextPanel = NSStackView(views: [
            directoryItemCount,
            selectedItemsCountDivider,
            selectedItemsCountString,
            itemSizeDivider,
            itemSize
        ])
        infoTextPanel.alignment = .centerY
        infoTextPanel.spacing = 8
        infoTextPanel.detachesHiddenViews = true
        // macOS: WinUI's 14 pt status text -> Finder's 11 pt secondary status bar text.
        for field in [directoryItemCount, selectedItemsCountString, itemSize] {
            field.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            field.textColor = .secondaryLabelColor
            field.lineBreakMode = .byTruncatingTail
        }
        // macOS: WinUI's 24 pt transparent buttons -> toolbar buttons at the status bar's text size.
        for button in [gitNetworkActions, gitBranch, openInIDE] {
            button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
            button.iconSize = 14
            button.heightAnchor.constraint(equalToConstant: 22).isActive = true
        }
        gitNetworkActions.click = { [weak self] in self?.showGitNetworkActions() }
        gitBranch.click = { [weak self] in self?.showBranchesFlyout() }
        branchesFlyout.behavior = .transient
        openInIDE.iconImage = NSImage(systemSymbolName: "chevron.left.forwardslash.chevron.right", accessibilityDescription: nil)
        openInIDE.click = { [weak self] in self?.showIDEActions() }
        devToolsChanges = devToolsSettings.propertyChanged.sink { [weak self] _ in self?.updateIDEAvailability() }
        let gitActionsPanel = NSStackView(views: [gitNetworkActions, branchNameDivider, gitBranch, openInIDE])
        gitActionsPanel.alignment = .centerY
        gitActionsPanel.spacing = 4
        gitActionsPanel.detachesHiddenViews = true
        // macOS: WinUI Rectangle separators -> AppKit hairline boxes.
        for divider in [selectedItemsCountDivider, itemSizeDivider, branchNameDivider] {
            divider.boxType = .custom
            divider.borderWidth = 0
            divider.fillColor = .separatorColor
            divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
            divider.heightAnchor.constraint(equalToConstant: 12).isActive = true
        }

        let topDivider = NSBox()
        topDivider.boxType = .custom
        topDivider.borderWidth = 0
        topDivider.fillColor = .separatorColor
        addSubview(topDivider)
        addSubview(infoTextPanel)
        addSubview(gitActionsPanel)
        topDivider.translatesAutoresizingMaskIntoConstraints = false
        infoTextPanel.translatesAutoresizingMaskIntoConstraints = false
        gitActionsPanel.translatesAutoresizingMaskIntoConstraints = false

        NSLayoutConstraint.activate([
            // macOS: Finder's 28 pt status bar in place of WinUI's 32 pt.
            heightAnchor.constraint(equalToConstant: 28),
            topDivider.topAnchor.constraint(equalTo: topAnchor),
            topDivider.leadingAnchor.constraint(equalTo: leadingAnchor),
            topDivider.trailingAnchor.constraint(equalTo: trailingAnchor),
            topDivider.heightAnchor.constraint(equalToConstant: 1),
            infoTextPanel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            infoTextPanel.trailingAnchor.constraint(lessThanOrEqualTo: gitActionsPanel.leadingAnchor, constant: -8),
            infoTextPanel.centerYAnchor.constraint(equalTo: centerYAnchor),
            gitActionsPanel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            gitActionsPanel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setInfoText(directoryItemCount: nil, selectedItemsCount: nil, itemSize: nil)
        updateGitInfo(isGitRepository: false, repositoryPath: nil, head: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is unavailable")
    }

    func update(from page: any IShellPage, format: StatusBarItemCountFormat) {
        let model = StatusBarViewModel(page: page, format: format)
        setInfoText(directoryItemCount: model.directoryItemCount, selectedItemsCount: model.selectedItemsCount, itemSize: model.itemSize)
        self.page = page as? BaseShellPage
        updateGitInfo(isGitRepository: page.isGitRepository, repositoryPath: page.gitRepositoryPath, head: self.page?.gitHead)
    }

    // Upstream's StatusBarViewModel.UpdateGitInfo; GitBranchDisplayName is the branch button's label.
    private func updateGitInfo(isGitRepository: Bool, repositoryPath: String?, head: BranchItem?) {
        let gitBranchDisplayName = isGitRepository && page?.pageType != .searchResults ? head?.name : nil
        for view in [gitNetworkActions, branchNameDivider, gitBranch] { view.isHidden = gitBranchDisplayName == nil }
        let ahead = head?.aheadBy ?? 0, behind = head?.behindBy ?? 0
        gitNetworkActions.label = "\(ahead) / \(behind)"
        gitNetworkActions.toolTip = "GitSyncStatusExtendedInfo".getLocalizedResource()
            .replacingOccurrences(of: "{0}", with: "\(ahead)").replacingOccurrences(of: "{1}", with: "\(behind)")
        gitBranch.label = gitBranchDisplayName ?? ""
        gitBranch.toolTip = "ManageBranches".getLocalizedResource()
        updateIDEAvailability()
    }

    private func updateIDEAvailability() {
        let localFolder = page?.workingDirectory != nil && page?.pageType != .searchResults
        let configured = !devToolsSettings.idePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let availableHere = devToolsSettings.openInIDEOption == .allLocations || page?.isGitRepository == true
        openInIDE.isHidden = !(localFolder && configured && availableHere)
        let label = "OpenInIDE".getLocalizedFormatResource(devToolsSettings.ideName)
        openInIDE.toolTip = label
        openInIDE.setAccessibilityLabel(label)
    }

    private func showIDEActions() {
        guard let page else { return }
        page.owner?.activate(page)
        if page.isGitRepository {
            let menu = App.commandMenu([.openInIDE, .openRepoInIDE])
            let y = openInIDE.isFlipped ? -4 : openInIDE.bounds.maxY + 4
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: openInIDE)
        } else {
            App.execute(Ioc.default.getRequiredService(ICommandManager.self).openInIDE, in: window)
        }
    }

    // The status bar sits at the window's bottom edge, so its menu and flyout open upward.
    private func showGitNetworkActions() {
        let menu = App.commandMenu([.gitPull, .gitPush, .gitSync])
        let height = menu.size.height + 4
        let y = gitNetworkActions.isFlipped ? -height : gitNetworkActions.bounds.maxY + height
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: y), in: gitNetworkActions)
    }

    private func showBranchesFlyout() {
        guard let repositoryPath = page?.gitRepositoryPath, let service = Ioc.default.getService(IVersionControlService.self) else { return }
        branchesFlyout.contentViewController = BranchesFlyout(repositoryPath, activeBranch: gitBranch.label, service: service,
                                                              close: { [weak self] in self?.branchesFlyout.close() })
        branchesFlyout.show(relativeTo: gitBranch.bounds, of: gitBranch, preferredEdge: gitBranch.isFlipped ? .minY : .maxY)
    }

    private func setInfoText(directoryItemCount: String?, selectedItemsCount: String?, itemSize: String?) {
        let fields = [self.directoryItemCount, selectedItemsCountString, self.itemSize]
        for (field, text) in zip(fields, [directoryItemCount, selectedItemsCount, itemSize]) {
            field.stringValue = text ?? ""
            field.isHidden = field.stringValue.isEmpty
        }
        selectedItemsCountDivider.isHidden = fields[0].isHidden || fields[1].isHidden
        itemSizeDivider.isHidden = fields[2].isHidden || (fields[0].isHidden && fields[1].isHidden)
    }
}

// macOS: the BranchesFlyout Flyout -> a popover with the Locals and Remotes switch, Create branch and the branch list.
@MainActor
private final class BranchesFlyout: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    // The first branch is always the active one.
    private static let activeBranchIndex = 0
    private let repositoryPath: String
    private let activeBranch: String
    private let service: any IVersionControlService
    private let close: () -> Void
    private var localBranches: [BranchItem] = []
    private var remoteBranches: [BranchItem] = []
    private let showLocals = NSSegmentedControl(labels: ["Locals".getLocalizedResource(), "Remotes".getLocalizedResource()],
                                                trackingMode: .selectOne, target: nil, action: nil)
    private let newBranchButton = NSButton(title: "CreateBranch".getLocalizedResource(), target: nil, action: nil)
    private let branchesList = NSTableView()

    private var branches: [BranchItem] { showLocals.selectedSegment == 0 ? localBranches : remoteBranches }

    init(_ repositoryPath: String, activeBranch: String, service: any IVersionControlService, close: @escaping () -> Void) {
        self.repositoryPath = repositoryPath
        self.activeBranch = activeBranch
        self.service = service
        self.close = close
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func loadView() {
        showLocals.selectedSegment = 0
        showLocals.target = self
        showLocals.action = #selector(showLocalsChanged)
        newBranchButton.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        newBranchButton.imagePosition = .imageLeading
        newBranchButton.bezelStyle = .accessoryBarAction
        newBranchButton.toolTip = "CreateBranch".getLocalizedResource()
        newBranchButton.target = self
        newBranchButton.action = #selector(newBranch)
        newBranchButton.isEnabled = false
        let header = NSStackView(views: [showLocals, NSView(), newBranchButton])
        header.edgeInsets = NSEdgeInsets(top: 8, left: 8, bottom: 8, right: 8)

        branchesList.addTableColumn(NSTableColumn(identifier: .init("Branch")))
        branchesList.headerView = nil
        branchesList.style = .inset
        branchesList.rowHeight = 28
        branchesList.dataSource = self
        branchesList.delegate = self
        let scroll = NSScrollView()
        scroll.documentView = branchesList
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false

        let stack = NSStackView(views: [header, scroll])
        stack.orientation = .vertical
        stack.spacing = 0
        stack.frame.size = NSSize(width: 300, height: 340)
        view = stack
        Task { await loadBranches() }
    }

    private func loadBranches() async {
        let branches = await service.getBranchNames(repositoryPath)
        localBranches = branches.filter { !$0.isRemote }
        remoteBranches = branches.filter(\.isRemote)
        newBranchButton.isEnabled = !localBranches.isEmpty
        branchesList.reloadData()
    }

    @objc private func showLocalsChanged() {
        branchesList.reloadData()
    }

    @objc private func newBranch() {
        close()
        let (repositoryPath, activeBranch, service) = (repositoryPath, localBranches[Self.activeBranchIndex].name, service)
        Task { await service.createNewBranchAsync(repositoryPath, activeBranch) }
    }

    // Choosing anything but the active local branch checks it out, as upstream's SelectedBranchIndex setter does.
    @objc private func branchClicked(_ sender: NSButton) {
        let row = sender.tag
        guard branches.indices.contains(row), row != Self.activeBranchIndex || showLocals.selectedSegment != 0 else { return }
        close()
        let (repositoryPath, name, service) = (repositoryPath, branches[row].name, service)
        Task { _ = await service.checkout(repositoryPath, name) }
    }

    @objc private func deleteBranch(_ sender: NSButton) {
        guard branches.indices.contains(sender.tag) else { return }
        close()
        let (repositoryPath, activeBranch, name, service) = (repositoryPath, activeBranch, branches[sender.tag].name, service)
        Task { await service.deleteBranchAsync(repositoryPath, activeBranch, name) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { branches.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let branch = branches[row]
        // A borderless button rather than a table click, so the row has a press action for VoiceOver too.
        let name = NSButton(title: branch.name, target: self, action: #selector(branchClicked(_:)))
        name.isBordered = false
        name.tag = row
        name.alignment = .left
        name.lineBreakMode = .byTruncatingTail
        if branch.isHead { name.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold) }
        let delete = NSButton(image: NSImage(systemSymbolName: "trash", accessibilityDescription: "Delete".getLocalizedResource())!,
                              target: self, action: #selector(deleteBranch(_:)))
        delete.isBordered = false
        delete.tag = row
        delete.toolTip = "Delete".getLocalizedResource()
        delete.isHidden = branch.isHead || branch.isRemote
        let cell = NSStackView(views: [name, NSView(), delete])
        cell.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
        return cell
    }
}
