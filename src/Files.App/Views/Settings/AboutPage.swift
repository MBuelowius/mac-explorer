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
            updateCard(),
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

    private func updateCard() -> SettingsCard {
        let checkTitle = "MacOS.CheckForUpdates".getLocalizedResource()
        let button = NSButton(title: checkTitle, target: nil, action: nil)
        let card = SettingsCard(header: "MacOS.Updates".getLocalizedResource(), icon: SettingsIcon.symbol("arrow.down.circle"),
                                content: button)
        let releases = ReleaseNotesViewModel()
        var releaseURL: URL?
        bindings.onAction(button) { [weak card, weak button] in
            if let releaseURL {
                NSWorkspace.shared.open(releaseURL)
                return
            }
            guard let card, let button else { return }
            button.isEnabled = false
            card.descriptionText = "MacOS.CheckingForUpdates".getLocalizedResource()
            Task { [weak card, weak button] in
                defer { button?.isEnabled = true }
                do {
                    let available = try await releases.loadReleasesAsync()
                    let installed = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
                    if let release = ReleaseNotesViewModel.latestUpdate(in: available, installedVersion: installed) {
                        releaseURL = releases.blogPostUrl.appending(path: "tag").appending(component: release.tagName)
                        card?.descriptionText = "MacOS.UpdateAvailable".getLocalizedFormatResource(release.tagName)
                        button?.title = "MacOS.ViewRelease".getLocalizedResource()
                    } else {
                        card?.descriptionText = "MacOS.NoUpdateAvailable".getLocalizedResource()
                    }
                } catch {
                    card?.descriptionText = "MacOS.UpdateCheckFailed".getLocalizedResource()
                }
            }
        }
        return card
    }

    private func linkCard(_ header: String, localized: Bool = true, icon: String? = nil,
                          _ action: @escaping () -> Void) -> SettingsCard {
        let card = SettingsCard(header: localized ? header.getLocalizedResource() : header, icon: icon.map(SettingsIcon.symbol))
        card.actionIconName = "arrow.up.forward.app"
        card.onClick = action
        return card
    }
}
