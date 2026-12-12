// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct InstallCertificateAction: IAction {
    unowned let ioc: Ioc

    private var content: any IContentPageContext { ioc.getRequiredService(IContentPageContext.self) }

    var label: String { "InstallCertificate".getLocalizedResource() }

    var description: String { "InstallCertificateDescription".getLocalizedFormatResource(content.selectedItems.count) }

    var category: ActionCategory { .install }

    var glyph: RichGlyph { RichGlyph("\u{EB95}") }

    var isExecutable: Bool {
        ![.recycleBin, .zipFolder].contains(content.pageType) && content.hasSelection && content.selectedItems.allSatisfy { item in
            ["cer", "crt", "p12", "pfx"].contains(URL(fileURLWithPath: item.itemPath ?? "").pathExtension.lowercased())
        }
    }

    // macOS: Windows certificate installation verb -> Keychain Access import UI.
    func executeAsync(_ parameter: Any?) async throws {
        let urls = try content.selectedItems.map { URL(fileURLWithPath: try $0.getRequiredPath()) }
        guard let application = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.keychainaccess") else {
            throw CocoaError(.fileNoSuchFile)
        }
        _ = try await NSWorkspace.shared.open(urls, withApplicationAt: application, configuration: NSWorkspace.OpenConfiguration())
    }
}
