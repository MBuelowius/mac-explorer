// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct OpenInIDEAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    private var devTools: any IDevToolsSettingsService { ioc.getRequiredService(IDevToolsSettingsService.self) }

    var label: String { "OpenInIDE".getLocalizedFormatResource(devTools.ideName) }

    var description: String { "OpenInIDEDescription".getLocalizedFormatResource(devTools.ideName) }

    var category: ActionCategory { .open }

    var isExecutable: Bool {
        content.folder != nil && !devTools.idePath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    // macOS: PowerShell IDE launch -> NSWorkspace for app bundles and Process with separate arguments for executables.
    func executeAsync(_ parameter: Any?) async throws {
        guard let path = content.shellPage?.workingDirectory else { return }
        let ide = URL(fileURLWithPath: devTools.idePath)
        do {
            if ide.pathExtension.lowercased() == "app" {
                _ = try await NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: ide, configuration: NSWorkspace.OpenConfiguration())
            } else {
                let process = Process()
                process.executableURL = ide
                process.arguments = [path]
                try process.run()
            }
        } catch {
            await DynamicDialogFactory.showForIDEErrorDialog(devTools.ideName)
        }
    }
}
