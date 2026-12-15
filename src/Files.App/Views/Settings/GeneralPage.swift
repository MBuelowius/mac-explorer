// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
final class GeneralPage: NSView, NSPopoverDelegate {
    private let viewModel = GeneralViewModel()
    private let bindings = SettingsBindings()
    private let restartTeachingTip = NSPopover()
    private var subscription: AnyCancellable?

    init() {
        super.init(frame: .zero)
        let vm = viewModel
        let b = bindings

        let appLanguagesComboBox = b.popup(vm, items: vm.appLanguages.map(\.name), index: \.selectedAppLanguageIndex,
                                           label: "Language".getLocalizedResource())
        let dateFormatChooser = b.popup(vm, items: vm.dateFormats.map(\.label), index: \.selectedDateTimeFormatIndex,
                                        label: "DateFormat".getLocalizedResource())
        // The samples show only while the list is open, as upstream's IsDropDownOpen-bound lines do.
        for (item, format) in zip(dateFormatChooser.itemArray, vm.dateFormats) { item.subtitle = "\(format.sample1)\n\(format.sample2)" }
        let dateFormat = SettingsCard(header: "DateFormat".getLocalizedResource(), icon: SettingsIcon.symbol("calendar.badge.clock"),
                                      content: dateFormatChooser)
        b.observe { [weak dateFormat] in dateFormat?.descriptionText = vm.dateFormatSample }

        let startup = SettingsExpander(
            header: "StartupSettings".getLocalizedResource(), icon: SettingsIcon.symbol("power"),
            content: b.popup(vm, items: [
                "SettingsOnStartupOpenANewTab/Content".getLocalizedResource(),
                "SettingsOnStartupContinueWhereYouLeftOff/Content".getLocalizedResource(),
                "SettingsOnStartupOpenASpecificPage/Content".getLocalizedResource()
            ], index: \.selectedStartupSettingIndex, label: "StartupSettings".getLocalizedResource()),
            itemsHeader: startupPages(),
            // macOS: Launch Services never starts a second instance, so the choice is a new tab or a new window for a
            // folder another app opens. The upstream string names Files and instances, hence MacOS.OpenTabInExistingInstance.
            items: [toggleCard("MacOS.OpenTabInExistingInstance", \.openTabInExistingInstance)]
        )
        b.observe { [weak startup] in startup?.isItemsHeaderVisible = vm.openASpecificPageOnStartup }

        let widgets = SettingsExpander(
            header: "Widgets".getLocalizedResource(), icon: SettingsIcon.symbol("square.grid.2x2"),
            items: [
                toggleCard("QuickAccess", \.showQuickAccessWidget),
                toggleCard("Drives", \.showDrivesWidget),
                toggleCard("NetworkLocations", \.showNetworkLocationsWidget),
                toggleCard("FileTags", \.showFileTagsWidget),
                toggleCard("RecentFiles", \.showRecentFilesWidget)
            ]
        )

        // macOS: ShowCreateAlternateDataStream, ShowSendToMenu and ShowPinToStart are left out (#19): APFS has
        // no alternate data streams, and macOS has no Send To folder or Start menu.
        let contextMenu = SettingsExpander(
            header: "ContextMenuOptions".getLocalizedResource(), icon: SettingsIcon.symbol("contextualmenu.and.cursorarrow"),
            items: [
                toggleCard("ShowOpenInNewTab", \.showOpenInNewTab),
                toggleCard("ShowOpenInNewWindow", \.showOpenInNewWindow),
                toggleCard("ShowOpenInNewPane", \.showOpenInNewPane),
                toggleCard("ShowCopyPath", \.showCopyPath),
                toggleCard("ShowCreateFolderWithSelection", \.showCreateFolderWithSelection),
                toggleCard("ShowCreateShortcut", \.showCreateShortcut),
                toggleCard("ShowPinToSideBar", \.showPinToSideBar),
                toggleCard("ShowCompressionOptions", \.showCompressionOptions),
                // macOS: upstream's string names Windows Terminal; the action opens Terminal.
                toggleCard("MacOS.ShowOpenTerminal", \.showOpenTerminal),
                toggleCard("ShowEditTagsMenu", \.showEditTagsMenu)
            ]
        )

        let page = SettingsPageLayout.stack([
            SettingsPageLayout.title("General".getLocalizedResource()),
            SettingsCard(header: "Language".getLocalizedResource(), icon: SettingsIcon.symbol("globe"), content: appLanguagesComboBox),
            dateFormat,
            startup,
            toggleCard("AlwaysSwitchToNewlyOpenedTab", \.alwaysSwitchToNewlyOpenedTab, icon: "arrow.left.arrow.right"),
            widgets,
            SettingsPageLayout.section("DualPane".getLocalizedResource()),
            toggleCard("SettingsMultitaskingAlwaysOpenDualPane", \.alwaysOpenDualPaneInNewTab, icon: "rectangle.split.2x1"),
            SettingsCard(header: "DualPaneSplitDirection".getLocalizedResource(), icon: SettingsIcon.symbol("rectangle.split.1x2"),
                         content: b.popup(vm, items: vm.shellPaneArrangementTypes.map(\.1), selection: \.selectedShellPaneArrangementType,
                                          label: "DualPaneSplitDirection".getLocalizedResource())),
            SettingsPageLayout.section("SettingsContextMenu/Text".getLocalizedResource()),
            contextMenu,
            SettingsPageLayout.section("Scrolling".getLocalizedResource()),
            toggleCard("EnableSmoothScrolling", \.enableSmoothScrolling, icon: "scroll"),
            SettingsCard(header: "ReverseTabScrollDirection".getLocalizedResource(), icon: SettingsIcon.symbol("arrow.up.arrow.down"),
                         content: b.popup(vm, items: ["DownMotionScrollsLeft".getLocalizedResource(), "DownMotionScrollsRight".getLocalizedResource()],
                                          index: \.selectedTabScrollDirectionIndex, label: "ReverseTabScrollDirection".getLocalizedResource()))
        ])
        fill(with: page)

        restartTeachingTip.behavior = .transient
        restartTeachingTip.delegate = self
        restartTeachingTip.contentViewController = restartContent()
        b.observe { [weak self, weak appLanguagesComboBox] in
            guard let self else { return }
            if vm.showRestartControl, !restartTeachingTip.isShown, let anchor = appLanguagesComboBox, anchor.window != nil {
                restartTeachingTip.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
            } else if !vm.showRestartControl, restartTeachingTip.isShown {
                restartTeachingTip.close()
            }
        }
        subscription = vm.propertyChanged.sink { [weak self] _ in self?.bindings.refresh() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    func popoverDidClose(_ notification: Notification) { viewModel.showRestartControl = false }

    private func toggleCard(_ header: String, _ keyPath: ReferenceWritableKeyPath<GeneralViewModel, Bool>, icon: String? = nil) -> SettingsCard {
        let header = header.getLocalizedResource()
        return SettingsCard(header: header, icon: icon.map(SettingsIcon.symbol),
                            content: bindings.toggle(viewModel, keyPath, label: header))
    }

    private func startupPages() -> NSView {
        let vm = viewModel
        let addPage = NSPopUpButton(frame: .zero, pullsDown: true)
        addPage.addItem(withTitle: "AddPage".getLocalizedResource())
        addPage.itemArray[0].image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        addPage.menu?.addItem(bindings.menuItem("Home".getLocalizedResource()) { vm.addPage("Home") })
        addPage.menu?.addItem(bindings.menuItem("Browse".getLocalizedResource()) { vm.addPage() })

        let pagesList = NSStackView()
        pagesList.orientation = .vertical
        pagesList.spacing = 0
        bindings.observe { [weak self, weak pagesList] in
            guard let self, let pagesList else { return }
            pagesList.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for page in vm.pagesOnStartupList {
                let row = pageRow(page)
                pagesList.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: pagesList.widthAnchor).isActive = true
            }
        }

        let addRow = NSView()
        addRow.fill(with: addPage, insets: .init(top: 0, left: 28, bottom: 0, right: 0))
        addPage.trailingAnchor.constraint(lessThanOrEqualTo: addRow.trailingAnchor).isActive = true
        let stack = NSStackView(views: [addRow, pagesList])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        pagesList.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        return stack
    }

    // ponytail: no drag reordering of startup pages yet; remove and re-add changes the order.
    private func pageRow(_ page: PageOnStartupViewModel) -> NSView {
        let text = NSTextField(labelWithString: page.text)
        text.lineBreakMode = .byTruncatingTail
        text.toolTip = page.text
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let remove = NSButton(image: NSImage(systemSymbolName: "trash", accessibilityDescription: "Remove".getLocalizedResource()) ?? NSImage(),
                              target: nil, action: nil)
        remove.bezelStyle = .accessoryBarAction
        remove.isBordered = false
        remove.toolTip = "Remove".getLocalizedResource()
        bindings.onAction(remove) { [weak self] in self?.viewModel.removePage(page) }
        let row = NSStackView(views: [text, remove])
        row.distribution = .fill
        text.setContentHuggingPriority(.init(1), for: .horizontal)
        row.edgeInsets = .init(top: 4, left: 28, bottom: 4, right: 0)
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        return row
    }

    private func restartContent() -> NSViewController {
        let message = NSTextField(wrappingLabelWithString: "RestartNotificationText/Text".getLocalizedResource())
        message.preferredMaxLayoutWidth = 296
        let yes = NSButton(title: "Yes".getLocalizedResource(), target: nil, action: nil)
        yes.keyEquivalent = "\r"
        bindings.onAction(yes) { [weak self] in self?.viewModel.doRestart() }
        let no = NSButton(title: "No".getLocalizedResource(), target: nil, action: nil)
        bindings.onAction(no) { [weak self] in self?.viewModel.doCancelRestart() }
        for button in [yes, no] { button.widthAnchor.constraint(greaterThanOrEqualToConstant: 140).isActive = true }
        let buttons = NSStackView(views: [yes, no])
        buttons.spacing = 8
        let stack = NSStackView(views: [message, buttons])
        stack.orientation = .vertical
        stack.alignment = .trailing
        stack.spacing = 8
        stack.edgeInsets = .init(top: 12, left: 12, bottom: 12, right: 12)
        let controller = NSViewController()
        controller.view = stack
        return controller
    }
}
