// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
enum BaseTransferItemAction {
    // macOS: WinUI DataPackage storage items -> NSPasteboard file URLs.
    static func copy(_ paths: [String]) throws {
        guard !paths.isEmpty else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let urls = paths.map { NSURL(fileURLWithPath: $0) }
        guard pasteboard.writeObjects(urls) else { throw CocoaError(.fileWriteUnknown) }
    }
}
