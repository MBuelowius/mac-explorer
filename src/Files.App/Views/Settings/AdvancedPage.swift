// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
final class AdvancedPage: NSView {
    private let viewModel = AdvancedViewModel()
    private let bindings = SettingsBindings()
    private var subscription: AnyCancellable?

    init() {
        super.init(frame: .zero)
        let vm = viewModel
        let b = bindings

        let exportSettings = linkCard("ExportSettings", icon: "square.and.arrow.up") { vm.exportSettings() }
        let importSettings = linkCard("ImportSettings", icon: "square.and.arrow.down") { vm.importSettings() }
        let editSettingsFile = linkCard("EditSettingsFile", icon: "doc.text") { [weak self] in
            App.execute(vm.commands.openSettingsFile, in: self?.window)
        }

        // macOS: upstream's strings name Windows startup and Task Manager; these name the login item and System Settings.
        let openInLogin = "MacOS.SettingsOpenInLogin".getLocalizedResource()
        let openOnStartupSwitch = NSSwitch()
        openOnStartupSwitch.setAccessibilityLabel(openInLogin)
        b.onAction(openOnStartupSwitch) { [weak openOnStartupSwitch] in
            guard let openOnStartupSwitch else { return }
            vm.openOnWindowsStartup = openOnStartupSwitch.state == .on
            vm.openFilesOnWindowsStartup()
        }
        let openOnStartup = SettingsCard(header: openInLogin, icon: SettingsIcon.symbol("person.badge.clock"), content: openOnStartupSwitch)
        let openOnStartupInfoBar = WarningInfoBar(message: "MacOS.OpenOnStartupDisabled".getLocalizedResource())
        b.observe { [weak openOnStartupSwitch, weak openOnStartup, weak openOnStartupInfoBar] in
            openOnStartupSwitch?.state = vm.openOnWindowsStartup ? .on : .off
            openOnStartup?.isEnabled = vm.canOpenOnWindowsStartup
            openOnStartupInfoBar?.isHidden = vm.canOpenOnWindowsStartup
        }

        let fullDiskAccess = SettingsCard(header: "MacOS.FullDiskAccessTitle".getLocalizedResource(),
                                          description: (FullDiskAccessHelper.isGranted ? "MacOS.FullDiskAccessGranted" : "MacOS.FullDiskAccessDescription").getLocalizedResource(),
                                          icon: SettingsIcon.symbol("lock.open"))
        fullDiskAccess.actionIconName = "arrow.up.forward.app"
        fullDiskAccess.onClick = { FullDiskAccessHelper.openSystemSettings() }

        let openOnStartupGroup = SettingsPageLayout.stack([openOnStartupInfoBar, openOnStartup])
        openOnStartupGroup.spacing = 0
        let showFlattenOptions = "ShowFlattenOptions".getLocalizedResource()
        let page = SettingsPageLayout.stack([
            SettingsPageLayout.title("Advanced".getLocalizedResource()),
            exportSettings,
            importSettings,
            editSettingsFile,
            openOnStartupGroup,
            fullDiskAccess,
            SettingsPageLayout.section("ExperimentalFeatureFlags".getLocalizedResource()),
            SettingsCard(header: showFlattenOptions, description: "ShowFlattenOptionsDescription".getLocalizedResource(),
                         icon: SettingsIcon.symbol("square.stack.3d.down.right"),
                         content: b.toggle(vm, \.showFlattenOptions, label: showFlattenOptions))
        ])
        fill(with: page)
        subscription = vm.propertyChanged.sink { [weak self] _ in self?.bindings.refresh() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func linkCard(_ header: String, icon: String, _ action: @escaping () -> Void) -> SettingsCard {
        let card = SettingsCard(header: header.getLocalizedResource(), icon: SettingsIcon.symbol(icon))
        card.actionIconName = "arrow.up.forward.app"
        card.onClick = action
        return card
    }
}

// macOS: WinUI InfoBar (Severity=Warning, not closable) -> a flat caution row in the card shape.
@MainActor
private final class WarningInfoBar: NSView {
    init(message: String) {
        super.init(frame: .zero)
        let icon = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle.fill",
                                              accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .systemOrange
        icon.setContentHuggingPriority(.required, for: .horizontal)
        let text = NSTextField(wrappingLabelWithString: message)
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [icon, text])
        row.alignment = .firstBaseline
        row.spacing = 12
        fill(with: row, insets: .init(top: 14, left: 16, bottom: 14, right: 16))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
        NSColor.systemOrange.withAlphaComponent(0.12).setFill()
        path.fill()
        App.brush("CardStrokeColorDefaultBrush").setStroke()
        path.stroke()
    }
}
