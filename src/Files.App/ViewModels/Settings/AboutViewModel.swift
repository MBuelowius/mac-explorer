// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class AboutViewModel {
    // macOS: Mac Explorer's own repository takes the GitHub, feature request and bug report links; upstream Files
    // stays as the credit in Third party libraries and its documentation stays as the Documentation link.
    static let gitHubRepoUrl = "https://github.com/MBuelowius/mac-explorer"
    static let documentationUrl = "https://files.community/docs"
    static let upstreamRepoUrl = "https://github.com/files-community/Files"

    // macOS: SupportUs, OpenDiscord, OpenCrowdin and OpenPrivacyPolicy are left out: they are Files' sponsorship,
    // community, translation and privacy channels, and would present Files as this app. The .NET and WinUI
    // library list is left out because the port ships none of them; Files itself and both licences take its place.

    private let generalSettingsService: any IGeneralSettingsService
    let commands: any ICommandManager

    init(generalSettingsService: any IGeneralSettingsService = Ioc.default.getRequiredService(IGeneralSettingsService.self),
         commands: any ICommandManager = Ioc.default.getRequiredService(ICommandManager.self)) {
        self.generalSettingsService = generalSettingsService
        self.commands = commands
    }

    // macOS: Package.Current.DisplayName -> the app name, so the page never shows "Files" as this app's name.
    var appName: String { "MacOS.ApplicationName".getLocalizedResource() }

    var version: String { "\("SettingsAboutVersionTitle".getLocalizedResource()) \(getAppVersion())" }

    // macOS: the package's Major.Minor.Build.Revision -> CFBundleShortVersionString with CFBundleVersion as the build.
    func getAppVersion() -> String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "0.0.0").\(info?["CFBundleVersion"] as? String ?? "0")"
    }

    // macOS: GetWindowsVersion -> the macOS version.
    func getWindowsVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    // Read only on a click: the getter creates and stores an ID when none exists.
    func getUserID() -> String { generalSettingsService.userId }

    func copyAppVersion() { copy(getAppVersion()) }
    func copyWindowsVersion() { copy(getWindowsVersion()) }
    func copyUserID() { copy(getUserID()) }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func doOpenDocumentation() { open(Self.documentationUrl) }
    func doSubmitFeatureRequest() { open("\(Self.gitHubRepoUrl)/issues/new?labels=enhancement") }

    // macOS: upstream's issue template reads files_version, windows_version and user_id; this repository has no
    // template, so the versions go into the issue body and the user ID stays private.
    func doSubmitBugReport() {
        var components = URLComponents(string: "\(Self.gitHubRepoUrl)/issues/new")!
        components.queryItems = [
            .init(name: "labels", value: "bug"),
            .init(name: "body", value: getVersionsQueryString())
        ]
        if let url = components.url { NSWorkspace.shared.open(url) }
    }

    func getVersionsQueryString() -> String {
        "\("AppVersion".getLocalizedResource()): \(getAppVersion())\n\("MacOS.MacOSVersion".getLocalizedResource()): \(getWindowsVersion())"
    }

    func doOpenGitHubRepo() { open(Self.gitHubRepoUrl) }
    func openUpstreamRepo() { open(Self.upstreamRepoUrl) }

    // macOS: the app's LocalFolder holds no log here -> the unified log in Console, as OpenLogFileAction does.
    func openLogLocation() { App.execute(commands.openLogFile, in: nil) }

    // Both licence files ship in the app bundle's Resources (scripts/build-app.sh).
    func openLicense(_ name: String) {
        if let url = Bundle.main.url(forResource: name, withExtension: nil) { NSWorkspace.shared.open(url) }
    }

    private func open(_ url: String) {
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}
