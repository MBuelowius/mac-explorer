// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
final class DevToolsSettingsService: BaseObservableJsonSettings, IDevToolsSettingsService {
    var openInIDEOption: OpenInIDEOption {
        get { get(.gitRepos, key: "OpenInIDEOption") }
        set { set(newValue, key: "OpenInIDEOption") }
    }

    // macOS: VS Code detection through the uninstall registry -> Launch Services bundle lookup.
    var idePath: String {
        get { get(Self.isVSCodeInstalled ? "code" : "", key: "IDEPath") }
        set { set(newValue, key: "IDEPath") }
    }

    var ideName: String {
        get { get(Self.isVSCodeInstalled ? "VisualStudioCode".getLocalizedResource() : "", key: "IDEName") }
        set { set(newValue, key: "IDEName") }
    }

    private static var isVSCodeInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.microsoft.VSCode") != nil
    }
}
