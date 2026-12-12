// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct OpenRepoInIDEAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var devTools: any IDevToolsSettingsService { ioc.getRequiredService(IDevToolsSettingsService.self) }

    var label: String { "OpenRepoInIDE".getLocalizedFormatResource(devTools.ideName) }

    var description: String { "OpenRepoInIDEDescription".getLocalizedFormatResource(devTools.ideName) }

    var category: ActionCategory { .open }

    var isExecutable: Bool {
        content.folder != nil && !devTools.idePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && content.isGitRepository
    }

    // macOS: PowerShell IDE launch -> NSWorkspace for app bundles and Process with separate arguments for executables.
    func executeAsync(_ parameter: Any?) async throws {
        guard let path = content.shellPage?.gitRepositoryPath else { return }
        let ide = URL(fileURLWithPath: devTools.idePath)
        if ide.pathExtension.lowercased() == "app" {
            _ = try await NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: ide, configuration: NSWorkspace.OpenConfiguration())
        } else {
            let process = Process()
            process.executableURL = ide
            process.arguments = [path]
            try process.run()
        }
    }
}
