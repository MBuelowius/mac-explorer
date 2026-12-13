// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct OpenTerminalAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "MacOS.OpenTerminal".getLocalizedResource() }

    var description: String { "OpenTerminalDescription".getLocalizedResource() }

    var category: ActionCategory { .open }

    var glyph: RichGlyph { RichGlyph("\u{E756}") }

    // macOS: Cmd+` cycles the app's windows system-wide, so Option is added.
    var hotKey: HotKey { HotKey(.oem3, .ctrlAlt) }

    var isAccessibleGlobally: Bool { true }

    var isExecutable: Bool {
        ![.none, .home, .recycleBin, .zipFolder, .releaseNotes, .settings].contains(content.pageType) && content.selectedItems.count <= 5 && paths.contains { $0.hasPrefix("/") }
    }

    private var paths: [String] {
        if content.hasSelection {
            return content.selectedItems.filter { $0.isFolder && !$0.isArchive }.compactMap(\.itemPath)
        }
        return [content.folder?.itemPath].compactMap { $0 }
    }

    // macOS: Windows Terminal process launch -> Terminal.app opens each local directory via NSWorkspace.
    static func openTerminal(_ paths: [String]) async throws {
        let urls = paths.filter { $0.hasPrefix("/") }.map { URL(fileURLWithPath: $0, isDirectory: true) }
        guard !urls.isEmpty else { return }
        guard let terminal = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else {
            throw CocoaError(.fileNoSuchFile)
        }
        _ = try await NSWorkspace.shared.open(urls, withApplicationAt: terminal, configuration: NSWorkspace.OpenConfiguration())
    }

    func executeAsync(_ parameter: Any?) async throws {
        try await Self.openTerminal(paths)
    }
}
