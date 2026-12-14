// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import UniformTypeIdentifiers

@MainActor
final class DevToolsViewModel {
    let propertyChanged = PassthroughSubject<String, Never>()
    private let devToolsSettingsService: any IDevToolsSettingsService
    private var subscription: AnyCancellable?

    // Upstream's Dictionary keeps insertion order; Swift's does not, so the options are ordered pairs.
    let openInIDEOptions: [(OpenInIDEOption, String)] = [
        (.gitRepos, "GitRepos".getLocalizedResource()),
        (.allLocations, "AllLocations".getLocalizedResource())
    ]

    // macOS: ConnectToGitHub and RemoveCredentials are left out (#19): git authenticates through the user's
    // credential helper (the macOS keychain), and the port has no GitHub device-flow sign-in to store or remove.

    var isEditingIDEConfig = false { didSet { propertyChanged.send("IsEditingIDEConfig") } }
    var isIDEPathValid = true { didSet { propertyChanged.send("IsIDEPathValid") } }
    var isIDENameValid = true { didSet { propertyChanged.send("IsIDENameValid") } }
    var canSaveIDEChanges: Bool { isIDENameValid && isIDEPathValid }

    var idePath = "" {
        didSet {
            guard idePath != oldValue else { return }
            isIDEPathValid = !idePath.trimmingCharacters(in: .whitespaces).isEmpty && !idePath.contains("\"")
                && !idePath.contains("'") && resolvedIDEPath() != nil
            propertyChanged.send("IDEPath")
        }
    }

    var ideName = "" {
        didSet {
            guard ideName != oldValue else { return }
            isIDENameValid = !ideName.isEmpty
            propertyChanged.send("IDEName")
        }
    }

    init(devToolsSettingsService: any IDevToolsSettingsService = Ioc.default.getRequiredService(IDevToolsSettingsService.self)) {
        self.devToolsSettingsService = devToolsSettingsService
        idePath = devToolsSettingsService.idePath
        ideName = devToolsSettingsService.ideName
        isIDEPathValid = true
        isIDENameValid = true
        subscription = devToolsSettingsService.propertyChanged.sink { [weak self] name in self?.refreshSettings(name) }
    }

    private func refreshSettings(_ name: String) {
        if name == "OpenInIDEOption" { propertyChanged.send("SelectedOpenInIDEOption") }
        guard !isEditingIDEConfig else { return }
        if name == "IDEPath" { idePath = devToolsSettingsService.idePath }
        if name == "IDEName" { ideName = devToolsSettingsService.ideName }
    }

    var selectedOpenInIDEOption: String {
        get { openInIDEOptions.first { $0.0 == devToolsSettingsService.openInIDEOption }?.1 ?? openInIDEOptions[0].1 }
        set {
            if let option = openInIDEOptions.first(where: { $0.1 == newValue })?.0 { devToolsSettingsService.openInIDEOption = option }
        }
    }

    func doCancelIDEChanges() {
        isEditingIDEConfig = false
        idePath = devToolsSettingsService.idePath
        ideName = devToolsSettingsService.ideName
        isIDEPathValid = true
        isIDENameValid = true
    }

    func doSaveIDEChanges() {
        isEditingIDEConfig = false
        isIDEPathValid = true
        isIDENameValid = true
        devToolsSettingsService.idePath = idePath
        devToolsSettingsService.ideName = ideName
    }

    func doStartEditingIDE() { isEditingIDEConfig = true }

    // macOS: the Win32 picker filtered to .exe/.bat/.cmd/.ahk -> NSOpenPanel for apps and executables in /Applications.
    func doOpenFilePickerForIDE() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application, .unixExecutable, .shellScript]
        panel.treatsFilePackagesAsDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url { idePath = url.path }
    }

    // macOS: PowerShell's `& path` -> NSWorkspace for app bundles and Process for executables, both without arguments.
    func doTestIDE() {
        guard let path = resolvedIDEPath() else {
            isIDEPathValid = false
            return
        }
        let url = URL(fileURLWithPath: path)
        if url.pathExtension.lowercased() == "app" {
            NSWorkspace.shared.openApplication(at: url, configuration: .init()) { [weak self] _, error in
                Task { @MainActor in self?.isIDEPathValid = error == nil }
            }
        } else {
            let process = Process()
            process.executableURL = url
            isIDEPathValid = (try? process.run()) != nil
        }
    }

    // CheckPathExists: the path itself, or an alias found on PATH (colon-separated here).
    func resolvedIDEPath() -> String? {
        if FileManager.default.fileExists(atPath: idePath) { return idePath }
        let paths = ProcessInfo.processInfo.environment["PATH"]?.split(separator: ":") ?? []
        return paths.map { "\($0)/\(idePath)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }
}
