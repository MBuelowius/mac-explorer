// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class AboutPage: NSView {
    private let viewModel = AboutViewModel()
    private let bindings = SettingsBindings()

    init() {
        super.init(frame: .zero)
        let vm = viewModel
        let b = bindings

        // Copying happens only from these menu items, never while the page is built.
        let copyVersionInfo = NSPopUpButton(frame: .zero, pullsDown: true)
        copyVersionInfo.addItem(withTitle: "Copy".getLocalizedResource())
        copyVersionInfo.menu?.addItem(b.menuItem("AppVersion".getLocalizedResource()) { vm.copyAppVersion() })
        copyVersionInfo.menu?.addItem(b.menuItem("MacOS.MacOSVersion".getLocalizedResource()) { vm.copyWindowsVersion() })
        copyVersionInfo.menu?.addItem(b.menuItem("UserID".getLocalizedResource()) { vm.copyUserID() })

        let feedback = SettingsExpander(
            header: "Feedback".getLocalizedResource(), icon: SettingsIcon.symbol("text.bubble"),
            items: [
                linkCard("SubmitFeatureRequest") { vm.doSubmitFeatureRequest() },
                linkCard("SubmitBugReport") { vm.doSubmitBugReport() }
            ]
        )

        let thirdPartyLibraries = SettingsExpander(
            header: "ThirdPartyLibraries".getLocalizedResource(), description: "MacOS.AboutCredits".getLocalizedResource(),
            icon: SettingsIcon.symbol("books.vertical"),
            items: [
                linkCard("Files", localized: false) { vm.openUpstreamRepo() },
                linkCard("LICENSE-MIT", localized: false) { vm.openLicense("LICENSE-MIT") },
                linkCard("LICENSE-MPL", localized: false) { vm.openLicense("LICENSE-MPL") }
            ]
        )

        fill(with: SettingsPageLayout.stack([
            SettingsPageLayout.title("About".getLocalizedResource()),
            SettingsCard(header: vm.appName, description: vm.version, icon: SettingsIcon.symbol("info.circle"), content: copyVersionInfo),
            SettingsPageLayout.section("HelpAndSupport".getLocalizedResource()),
            linkCard("Documentation", icon: "book") { vm.doOpenDocumentation() },
            feedback,
            linkCard("OpenLogLocation", icon: "doc.text.magnifyingglass") { vm.openLogLocation() },
            SettingsPageLayout.section("OpenSource".getLocalizedResource()),
            thirdPartyLibraries,
            linkCard("OpenGitHubRepo", icon: "chevron.left.forwardslash.chevron.right") { vm.doOpenGitHubRepo() }
        ]))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is unavailable") }

    private func linkCard(_ header: String, localized: Bool = true, icon: String? = nil,
                          _ action: @escaping () -> Void) -> SettingsCard {
        let card = SettingsCard(header: localized ? header.getLocalizedResource() : header, icon: icon.map(SettingsIcon.symbol))
        card.actionIconName = "arrow.up.forward.app"
        card.onClick = action
        return card
    }
}
