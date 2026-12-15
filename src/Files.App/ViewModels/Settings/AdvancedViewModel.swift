// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine
import FilesShared
import ServiceManagement
import UniformTypeIdentifiers

@MainActor
final class AdvancedViewModel {
    // Constants.LocalSettings entry names, so an archive opens in either app.
    static let userSettingsFileName = "user_settings.json"
    static let fileTagSettingsFileName = "filetags.json"

    let propertyChanged = PassthroughSubject<String, Never>()
    private let userSettingsService: any IUserSettingsService
    private let fileTagsSettingsService: any IFileTagsSettingsService
    let commands: any ICommandManager
    private let logger = FileLoggerProvider().createLogger("Settings")
    private var subscription: AnyCancellable?

    // macOS: SetAsDefaultFileManager and SetAsOpenFileDialog are left out (#19): Finder cannot be replaced as the
    // folder handler or the system open and save panels. The Dev-only CacheThumbnails expander is left out too:
    // its upstream commands are TODO stubs and the port has no thumbnail cache.
    // macOS: CloseToBackground and ShowSystemTrayIcon are left out (#19): a Mac app keeps running in the Dock
    // after its last window closes, and there is no tray to reopen it from.

    // macOS: Windows StartupTask -> SMAppService.mainApp login item. Upstream's names stay.
    var openOnWindowsStartup = false { didSet { propertyChanged.send("OpenOnWindowsStartup") } }
    var canOpenOnWindowsStartup = false { didSet { propertyChanged.send("CanOpenOnWindowsStartup") } }

    init(userSettingsService: any IUserSettingsService = Ioc.default.getRequiredService(IUserSettingsService.self),
         fileTagsSettingsService: any IFileTagsSettingsService = Ioc.default.getRequiredService(IFileTagsSettingsService.self),
         commands: any ICommandManager = Ioc.default.getRequiredService(ICommandManager.self)) {
        self.userSettingsService = userSettingsService
        self.fileTagsSettingsService = fileTagsSettingsService
        self.commands = commands
        subscription = userSettingsService.generalSettingsService.propertyChanged.sink { [weak self] key in
            self?.propertyChanged.send(key)
        }
        detectOpenFilesAtStartup()
    }

    var showFlattenOptions: Bool {
        get { userSettingsService.generalSettingsService.showFlattenOptions }
        set { userSettingsService.generalSettingsService.showFlattenOptions = newValue }
    }

    // Only the switch calls this, so building the page (or the search index) never registers a login item.
    func openFilesOnWindowsStartup() {
        guard Self.startupState(SMAppService.mainApp.status).isOn != openOnWindowsStartup else { return }
        do {
            if openOnWindowsStartup { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
        } catch {
            logger.warning("Could not change the login item: \(error.localizedDescription, privacy: .public)")
        }
        detectOpenFilesAtStartup()
    }

    func detectOpenFilesAtStartup() {
        let state = Self.startupState(SMAppService.mainApp.status)
        canOpenOnWindowsStartup = state.canChange
        openOnWindowsStartup = state.isOn
    }

    // requiresApproval is StartupTaskState.DisabledByUser: registered, but turned off in Login Items.
    // mainApp reports notFound until its first registration, so it counts as not registered.
    static func startupState(_ status: SMAppService.Status) -> (canChange: Bool, isOn: Bool) {
        switch status {
        case .enabled: (true, true)
        case .requiresApproval: (false, false)
        default: (true, false)
        }
    }

    func exportSettings() {
        // macOS: the Win32 save dialog -> NSSavePanel; the .zip content type appends the extension.
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.directoryURL = .desktopDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try exportSettings(to: url) } catch {
            logger.warning("Error exporting settings: \(error.localizedDescription, privacy: .public)")
        }
    }

    func importSettings() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        panel.directoryURL = .desktopDirectory
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try importSettings(from: url) } catch {
            logger.warning("Error importing settings: \(error.localizedDescription, privacy: .public)")
            Task {
                _ = await DialogDisplayHelper.showDialogAsync("SettingsImportErrorTitle".getLocalizedResource(),
                                                              "SettingsImportErrorDescription".getLocalizedResource())
            }
        }
    }

    // macOS: filetags.db and user_settings.db are not written or read: tags live in Finder's tag attribute and
    // layout preferences have no database here, so the archive holds the two JSON files.
    func exportSettings(to url: URL) throws {
        let staging = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: staging) }
        let files = [
            (Self.userSettingsFileName, userSettingsService.exportSettings()),
            (Self.fileTagSettingsFileName, fileTagsSettingsService.exportSettings())
        ]
        for (name, json) in files {
            guard let json = json as? String else { throw CocoaError(.fileWriteUnknown) }
            try Data(json.utf8).write(to: staging.appending(path: name))
        }
        // zip adds to an existing archive, and the save panel has already confirmed the overwrite.
        try? FileManager.default.removeItem(at: url)
        try Self.run("/usr/bin/zip", ["-q", "-j", "-X", url.path] + files.map { staging.appending(path: $0.0).path })
    }

    func importSettings(from url: URL) throws {
        let staging = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: staging) }
        try Self.run("/usr/bin/unzip", ["-q", "-o", url.path, Self.userSettingsFileName, Self.fileTagSettingsFileName, "-d", staging.path])
        let settings = try String(contentsOf: staging.appending(path: Self.userSettingsFileName), encoding: .utf8)
        let tags = try String(contentsOf: staging.appending(path: Self.fileTagSettingsFileName), encoding: .utf8)
        guard userSettingsService.importSettings(settings), fileTagsSettingsService.importSettings(tags) else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.fileReadCorruptFile) }
    }
}
