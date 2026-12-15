// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine

@MainActor
final class FoldersPage: NSView {
    private let viewModel = FoldersViewModel()
    private let aliasesViewModel = FolderAliasesViewModel()
    private let bindings = SettingsBindings()
    private let restoreDefaultAliasesTeachingTip = NSPopover()
    private let deleteAliasConfirmationTeachingTip = NSPopover()
    private var aliasPendingDeletion: FolderAliasItem?
    private weak var restoreAnchor: NSView?
    private var subscriptions: Set<AnyCancellable> = []

    init() {
        super.init(frame: .zero)
        let vm = viewModel
        let b = bindings

        // macOS: ShowProtectedSystemFiles and AreAlternateStreamsVisible are left out (#19): macOS has no protected
        // operating system file attribute beyond the hidden flag, and APFS has no alternate data streams.
        let hiddenItems = SettingsExpander(header: "HiddenItems".getLocalizedResource(), icon: SettingsIcon.symbol("eye.slash"), items: [
            toggleCard("SettingsFilesAndFoldersShowHiddenItems", \.showHiddenItems),
            toggleCard("ShowDotFiles", \.showDotFiles)
        ])

        let singleClickToOpen = SettingsExpander(
            header: "SingleClickToOpen".getLocalizedResource(), icon: SettingsIcon.symbol("cursorarrow.click"),
            items: [
                popupCard("Files", label: "OpenFilesWithOneClick", \.selectedOpenFilesWithSingleClickOption),
                popupCard("Folders", label: "OpenFolderWithOneClick", \.selectedOpenFoldersWithSingleClickOption),
                popupCard("SingleClickFoldersInColumnsViewHeader", label: "OpenFolderWithOneClickInColumnsView",
                          \.selectedOpenFoldersInColumnsViewWithSingleClickOption)
            ]
        )

        let naturalLanguageSearch = toggleCard("SettingsNaturalLanguageSearch", \.enableNaturalLanguageSearch,
                                               icon: SettingsIcon.symbol("text.magnifyingglass"))
        naturalLanguageSearch.isHidden = !vm.isNaturalLanguageSearchSupported

        let page = SettingsPageLayout.stack([
            SettingsPageLayout.title("FilesAndFolders".getLocalizedResource()),
            SettingsPageLayout.section("Display".getLocalizedResource()),
            hiddenItems,
            toggleCard("SettingsFilesAndFoldersShowFileExtensions", \.showFileExtensions, icon: SettingsIcon.symbol("doc.badge.ellipsis")),
            toggleCard("SettingsFilesAndFoldersShowThumbnails", \.showThumbnails, icon: SettingsIcon.symbol("photo")),
            toggleCard("ShowCheckboxesWhenSelectingItems", \.showCheckboxesWhenSelectingItems, icon: SettingsIcon.symbol("checkmark.square")),
            SettingsPageLayout.section("Behaviors".getLocalizedResource()),
            singleClickToOpen,
            toggleCard("OpenFoldersInNewTab", \.openFoldersNewTab, icon: SettingsIcon.path(Self.openFoldersInNewTabIcon)),
            SettingsCard(header: "ShowConfirmationWhenDeletingItems".getLocalizedResource(), icon: SettingsIcon.symbol("trash"),
                         content: b.popup(vm, items: ["Always", "PermanentDeletionOnly", "Never"].map { $0.getLocalizedResource() },
                                          index: \.selectedDeleteConfirmationPolicyIndex,
                                          label: "ShowConfirmationWhenDeletingItems".getLocalizedResource())),
            toggleCard("ShowFileExtensionWarning", \.showFileExtensionWarning, icon: SettingsIcon.symbol("exclamationmark.triangle")),
            toggleCard("SelectFilesAndFoldersOnHover", \.selectFilesOnHover, icon: SettingsIcon.symbol("cursorarrow.rays")),
            toggleCard("DoubleClickBlankSpaceToGoUp", \.doubleClickToGoUp, icon: SettingsIcon.symbol("arrow.up")),
            toggleCard("ScrollToPreviousFolderWhenNavigatingUp", \.scrollToPreviousFolderWhenNavigatingUp,
                       icon: SettingsIcon.symbol("arrow.up.and.down.text.horizontal")),
            SettingsCard(header: "SizeFormat".getLocalizedResource(), icon: SettingsIcon.symbol("ruler"),
                         content: b.popup(vm, items: vm.sizeUnitsOptions.map(\.1), selection: \.sizeUnitFormat,
                                          label: "SizeFormat".getLocalizedResource())),
            SettingsExpander(header: "CalculateFolderSizes".getLocalizedResource(), icon: SettingsIcon.symbol("internaldrive"),
                             content: b.toggle(vm, \.calculateFolderSizes, label: "CalculateFolderSizes".getLocalizedResource()),
                             itemsHeader: InfoBar(message: "ShowFolderSizesWarning".getLocalizedResource(), severity: .warning),
                             isExpanded: true),
            naturalLanguageSearch,
            folderAliases()
        ])
        fill(with: page)

        for tip in [restoreDefaultAliasesTeachingTip, deleteAliasConfirmationTeachingTip] { tip.behavior = .transient }
        restoreDefaultAliasesTeachingTip.contentViewController = confirmation("RestoreDefaultFolderAliasesConfirmation") { [weak self] in
            self?.aliasesViewModel.restoreDefaults()
        }
        deleteAliasConfirmationTeachingTip.contentViewController = confirmation("DeleteFolderAliasConfirmation") { [weak self] in
            guard let self, let item = aliasPendingDeletion else { return }
            aliasesViewModel.remove(item)
            aliasPendingDeletion = nil
        }

        vm.propertyChanged.merge(with: aliasesViewModel.propertyChanged)
            .sink { [weak self] _ in self?.bindings.refresh() }.store(in: &subscriptions)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // Upstream starts watching on Loaded and stops on Unloaded; the settings search builds pages that never load.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { aliasesViewModel.stopWatching() } else { aliasesViewModel.startWatching() }
    }

    private func toggleCard(_ header: String, _ keyPath: ReferenceWritableKeyPath<FoldersViewModel, Bool>, icon: NSView? = nil) -> SettingsCard {
        let header = header.getLocalizedResource()
        return SettingsCard(header: header, icon: icon, content: bindings.toggle(viewModel, keyPath, label: header))
    }

    private func popupCard(_ header: String, label: String, _ keyPath: ReferenceWritableKeyPath<FoldersViewModel, String>) -> SettingsCard {
        let popup = bindings.popup(viewModel, items: viewModel.singleClickOpenModeOptions.map(\.1), selection: keyPath,
                                   label: label.getLocalizedResource())
        return SettingsCard(header: header.getLocalizedResource(), content: popup)
    }

    private func folderAliases() -> SettingsExpander {
        let menu = NSMenu()
        let restore = bindings.menuItem("RestoreDefaults".getLocalizedResource()) { [weak self] in self?.showRestoreDefaultAliasesTip() }
        restore.image = NSImage(systemSymbolName: "arrow.counterclockwise", accessibilityDescription: nil)
        menu.addItem(restore)
        // macOS: SplitButton -> NSComboButton, whose arrow opens the Restore defaults menu.
        let addAliasSplitButton = NSComboButton(title: "AddAlias".getLocalizedResource(), menu: menu, target: nil, action: nil)
        bindings.onAction(addAliasSplitButton) { [weak self] in self?.showAliasEditorDialog(nil) }

        let emptyState = InfoBar(message: "FolderAliasesEmptyState".getLocalizedResource(), severity: .informational)
        let rows = NSStackView()
        rows.orientation = .vertical
        rows.spacing = 0
        rows.edgeInsets = .init(top: 4, left: 0, bottom: 4, right: 0)
        bindings.observe { [weak self, weak emptyState, weak rows] in
            guard let self, let rows else { return }
            emptyState?.isHidden = !aliasesViewModel.isEmpty
            rows.isHidden = aliasesViewModel.isEmpty
            rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
            for alias in aliasesViewModel.aliases {
                let row = aliasRow(alias)
                rows.addArrangedSubview(row)
                row.widthAnchor.constraint(equalTo: rows.widthAnchor).isActive = true
            }
        }
        let header = NSStackView(views: [emptyState, rows])
        header.orientation = .vertical
        header.spacing = 0
        for view in header.arrangedSubviews { view.widthAnchor.constraint(equalTo: header.widthAnchor).isActive = true }
        let expander = SettingsExpander(header: "FolderAliases".getLocalizedResource(), icon: SettingsIcon.symbol("at"),
                                        content: addAliasSplitButton, itemsHeader: header)
        restoreAnchor = addAliasSplitButton
        return expander
    }

    private func showRestoreDefaultAliasesTip() {
        guard let anchor = restoreAnchor, anchor.window != nil else { return }
        restoreDefaultAliasesTeachingTip.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    }

    private func aliasRow(_ alias: FolderAliasItem) -> NSView {
        let name = NSTextField(labelWithString: alias.name)
        name.lineBreakMode = .byTruncatingTail
        let path = NSTextField(labelWithString: alias.path)
        path.lineBreakMode = .byTruncatingTail
        path.textColor = App.brush("TextFillColorSecondaryBrush")
        path.toolTip = alias.path
        for label in [name, path] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal) }
        let edit = iconButton("pencil", "Edit") { [weak self] _ in self?.showAliasEditorDialog(alias) }
        let delete = iconButton("trash", "Delete") { [weak self] button in
            guard let self else { return }
            aliasPendingDeletion = alias
            deleteAliasConfirmationTeachingTip.show(relativeTo: button.bounds, of: button, preferredEdge: .minX)
        }
        let actions = NSStackView(views: [edit, delete])
        actions.spacing = 4
        let row = NSStackView(views: [name, path, actions])
        row.spacing = 12
        row.edgeInsets = .init(top: 0, left: 28, bottom: 0, right: 0)
        row.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        // Name *, folder 2*, actions Auto.
        path.widthAnchor.constraint(equalTo: name.widthAnchor, multiplier: 2).isActive = true
        actions.setContentHuggingPriority(.required, for: .horizontal)
        return row
    }

    private func iconButton(_ symbol: String, _ label: String, _ handler: @escaping (NSButton) -> Void) -> NSButton {
        let text = label.getLocalizedResource()
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: text) ?? NSImage(), target: nil, action: nil)
        button.bezelStyle = .accessoryBarAction
        button.toolTip = text
        button.widthAnchor.constraint(equalToConstant: 32).isActive = true
        button.heightAnchor.constraint(equalToConstant: 32).isActive = true
        bindings.onAction(button) { [weak button] in if let button { handler(button) } }
        return button
    }

    private func showAliasEditorDialog(_ itemToEdit: FolderAliasItem?) {
        guard let window else { return }
        FolderAliasEditorDialog(aliasesViewModel, itemToEdit: itemToEdit).tryShow(for: window)
    }

    // TeachingTip with Yes (accent) and No buttons.
    private func confirmation(_ subtitle: String, onYes: @escaping () -> Void) -> NSViewController {
        let message = NSTextField(wrappingLabelWithString: subtitle.getLocalizedResource())
        message.preferredMaxLayoutWidth = 296
        let yes = NSButton(title: "Yes".getLocalizedResource(), target: nil, action: nil)
        yes.keyEquivalent = "\r"
        let no = NSButton(title: "No".getLocalizedResource(), target: nil, action: nil)
        bindings.onAction(yes) { [weak self] in
            self?.closeTips()
            onYes()
        }
        bindings.onAction(no) { [weak self] in self?.closeTips() }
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

    private func closeTips() {
        restoreDefaultAliasesTeachingTip.close()
        deleteAliasConfirmationTeachingTip.close()
    }

    private static let openFoldersInNewTabIcon = "m2.5,13c-.83,0-1.5-.67-1.5-1.5V2.5c0-.83.67-1.5,1.5-1.5h2.5v1.5c0,.83.67,1.5,1.5,1.5h6.5v2.21c.35.1.68.23,1,.39V2.5C14,1.12,12.88,0,11.5,0H2.5C1.12,0,0,1.12,0,2.5v9c0,1.38,1.12,2.5,2.5,2.5h4.1c-.16-.32-.29-.65-.39-1h-3.71ZM6,1h5.5c.83,0,1.5.67,1.5,1.5v.5h-6.5c-.28,0-.5-.22-.5-.5v-1.5Zm8.68,7.32c-.84-.84-1.99-1.32-3.18-1.32s-2.34.47-3.18,1.32c-.84.84-1.32,1.99-1.32,3.18s.47,2.34,1.32,3.18c.84.84,1.99,1.32,3.18,1.32s2.34-.47,3.18-1.32c.84-.84,1.32-1.99,1.32-3.18s-.47-2.34-1.32-3.18Zm-.68,4.18c0,.13-.05.26-.15.35-.09.09-.22.15-.35.15s-.26-.05-.35-.15c-.09-.09-.15-.22-.15-.35v-1.74l-2.62,2.62c-.1.1-.24.16-.38.16s-.28-.06-.38-.16c-.1-.1-.16-.24-.16-.38s.06-.28.16-.38l2.62-2.62h-1.74c-.13,0-.26-.05-.35-.15-.09-.09-.15-.22-.15-.35s.05-.26.15-.35c.09-.09.22-.15.35-.15h3c.13,0,.26.05.35.15.09.09.15.22.15.35v3Z"
}

// macOS: the InfoBar these expanders host -> a borderless message box with the severity icon and fill, inset in the
// settings group with 6 pt corners like the group's other inset content.
@MainActor
private final class InfoBar: NSView {
    enum Severity { case informational, warning }

    private let severity: Severity

    init(message: String, severity: Severity) {
        self.severity = severity
        super.init(frame: .zero)
        let icon = NSImageView(image: NSImage(systemSymbolName: severity == .warning ? "exclamationmark.circle.fill" : "info.circle.fill",
                                              accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = severity == .warning ? .systemOrange : .controlAccentColor
        icon.symbolConfiguration = .init(pointSize: 14, weight: .regular)
        let text = NSTextField(wrappingLabelWithString: message)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [icon, text])
        row.alignment = .top
        row.spacing = 12
        fill(with: row, insets: .init(top: 10, left: 12, bottom: 10, right: 12))
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
        setAccessibilityLabel(message)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    // SystemFillColorCautionBackground and SystemFillColorAttentionBackground.
    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let argb: UInt32 = switch (severity, dark) {
        case (.warning, false): 0xFFFFF4CE
        case (.warning, true): 0xFF433519
        case (.informational, false): 0x80F6F6F6
        case (.informational, true): 0x08FFFFFF
        }
        NSColor(argb: argb).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}
