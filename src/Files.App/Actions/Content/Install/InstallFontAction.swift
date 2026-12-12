// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct InstallFontAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "InstallFont".getLocalizedResource() }

    var description: String { "InstallFontDescription".getLocalizedFormatResource(content.selectedItems.count) }

    var category: ActionCategory { .install }

    var glyph: RichGlyph { RichGlyph(themedIconStyle: "App.ThemedIcons.Actions.FontInstall") }

    var isExecutable: Bool {
        ![.recycleBin, .zipFolder].contains(content.pageType) && content.hasSelection && content.selectedItems.allSatisfy { item in
            ["ttf", "otf", "ttc", "dfont", "otc"].contains(URL(fileURLWithPath: item.itemPath ?? "").pathExtension.lowercased())
        }
    }

    // macOS: Win32 font installation -> Font Book installation UI.
    func executeAsync(_ parameter: Any?) async throws {
        let urls = try content.selectedItems.map { URL(fileURLWithPath: try $0.getRequiredPath()) }
        guard let application = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.FontBook") else {
            throw CocoaError(.fileNoSuchFile)
        }
        _ = try await NSWorkspace.shared.open(urls, withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration())
    }
}
