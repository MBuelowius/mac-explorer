// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
final class LayoutPage: NSView, NSPopoverDelegate {
    private let viewModel = LayoutViewModel()
    private let bindings = SettingsBindings()
    private let adaptiveDisabledTeachingTip = NSPopover()
    private var subscription: AnyCancellable?

    init() {
        super.init(frame: .zero)
        let vm = viewModel
        let b = bindings

        let syncPreferencesToggleSwitch = b.toggle(vm, \.syncFolderPreferencesAcrossDirectories,
                                                   label: "SyncFolderPreferencesAcrossDirectories".getLocalizedResource())
        let resetPreferences = NSButton(title: "ResetDefaults".getLocalizedResource(), target: nil, action: nil)
        b.onAction(resetPreferences) { vm.resetLayoutPreferences() }

        let layoutType = popup(["Details", "List", "Cards", "Columns", "Grid", "Adaptive"], \.selectedDefaultLayoutModeIndex, label: "LayoutType")
        // Adaptive needs per-folder preferences, so it is unavailable while they are synced.
        layoutType.menu?.autoenablesItems = false
        b.observe { [weak layoutType] in layoutType?.item(at: 5)?.isEnabled = !vm.syncFolderPreferencesAcrossDirectories }

        let sortBy = SettingsExpander(
            header: "SortBy".getLocalizedResource(), icon: SettingsIcon.symbol("arrow.up.arrow.down"),
            content: popup(["Name", "DateModifiedLowerCase", "DateCreated", "Size", "Type", "Tag"], \.selectedDefaultSortingIndex, label: "SortBy"),
            items: [
                toggleCard("SortInDescendingOrder", \.sortInDescendingOrder),
                SettingsCard(header: "SortPriority".getLocalizedResource(),
                             content: popup(["SortFoldersFirst", "SortFilesFirst", "SortFilesAndFoldersTogether"],
                                            \.selectedDefaultSortPriorityIndex, label: "SortPriority"))
            ]
        )

        let groupInDescendingOrder = toggleCard("GroupInDescendingOrder", \.groupInDescendingOrder)
        let groupByDateUnit = SettingsCard(header: "GroupByDateUnit".getLocalizedResource(),
                                           content: popup(["Year", "Month", "Day"], \.selectedDefaultGroupByDateUnitIndex, label: "GroupByDateUnit"))
        b.observe { [weak groupInDescendingOrder, weak groupByDateUnit] in
            (groupInDescendingOrder?.content as? NSControl)?.isEnabled = vm.isDefaultGrouped
            (groupByDateUnit?.content as? NSControl)?.isEnabled = vm.isGroupByDate
        }
        let groupBy = SettingsExpander(
            header: "GroupBy".getLocalizedResource(), icon: SettingsIcon.symbol("rectangle.3.group"),
            content: popup(["None", "Name", "DateModifiedLowerCase", "DateCreated", "Size", "Type", "Tag"],
                           \.selectedDefaultGroupingIndex, label: "GroupBy"),
            items: [groupInDescendingOrder, groupByDateUnit]
        )

        // macOS: the Windows property columns upstream appends to these lists are left out (#19).
        let columns = SettingsExpander(header: "Columns".getLocalizedResource(), icon: SettingsIcon.symbol("tablecells"), items: [
            toggleCard("TagColumn", \.showFileTagColumn),
            toggleCard("SizeColumn", \.showSizeColumn),
            toggleCard("TypeColumn", \.showTypeColumn),
            toggleCard("DateColumn", \.showDateColumn),
            toggleCard("DateCreatedColumn", \.showDateCreatedColumn)
        ])

        let page = SettingsPageLayout.stack([
            SettingsPageLayout.title("Layout".getLocalizedResource()),
            SettingsCard(header: "SyncFolderPreferencesAcrossDirectories".getLocalizedResource(),
                         icon: SettingsIcon.symbol("arrow.triangle.2.circlepath"), content: syncPreferencesToggleSwitch),
            SettingsCard(header: "ResetFolderPreferences".getLocalizedResource(), content: resetPreferences),
            SettingsCard(header: "LayoutType".getLocalizedResource(), icon: SettingsIcon.symbol("rectangle.grid.1x2"), content: layoutType),
            SettingsPageLayout.section("SortingAndGrouping".getLocalizedResource()),
            sortBy,
            groupBy,
            SettingsPageLayout.section("DetailsView".getLocalizedResource()),
            toggleCard("AutoSizeColumnsInDetailsLayout", \.autoSizeColumnsInDetailsLayout, icon: "arrow.left.and.right"),
            columns
        ])
        fill(with: page)

        adaptiveDisabledTeachingTip.behavior = .transient
        adaptiveDisabledTeachingTip.delegate = self
        adaptiveDisabledTeachingTip.contentViewController = adaptiveDisabledContent()
        b.observe { [weak self, weak syncPreferencesToggleSwitch] in
            guard let self else { return }
            if vm.showAdaptiveDisabledTeachingTip, !adaptiveDisabledTeachingTip.isShown,
               let anchor = syncPreferencesToggleSwitch, anchor.window != nil {
                adaptiveDisabledTeachingTip.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
            }
        }
        subscription = vm.propertyChanged.sink { [weak self] _ in self?.bindings.refresh() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func popoverDidClose(_ notification: Notification) { viewModel.showAdaptiveDisabledTeachingTip = false }

    private func popup(_ items: [String], _ keyPath: ReferenceWritableKeyPath<LayoutViewModel, Int>, label: String) -> NSPopUpButton {
        bindings.popup(viewModel, items: items.map { $0.getLocalizedResource() }, index: keyPath, label: label.getLocalizedResource())
    }

    private func toggleCard(_ header: String, _ keyPath: ReferenceWritableKeyPath<LayoutViewModel, Bool>, icon: String? = nil) -> SettingsCard {
        let header = header.getLocalizedResource()
        return SettingsCard(header: header, icon: icon.map(SettingsIcon.symbol), content: bindings.toggle(viewModel, keyPath, label: header))
    }

    // TeachingTip with a subtitle and an OK close button.
    private func adaptiveDisabledContent() -> NSViewController {
        let message = NSTextField(wrappingLabelWithString: "AdaptiveLayoutDisabledNotification".getLocalizedResource())
        message.preferredMaxLayoutWidth = 296
        let ok = NSButton(title: "OK".getLocalizedResource(), target: nil, action: nil)
        ok.keyEquivalent = "\r"
        ok.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true
        bindings.onAction(ok) { [weak self] in self?.adaptiveDisabledTeachingTip.close() }
        let stack = NSStackView(views: [message, ok])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 8
        stack.edgeInsets = .init(top: 12, left: 12, bottom: 12, right: 12)
        let controller = NSViewController()
        controller.view = stack
        return controller
    }
}
