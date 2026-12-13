// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
enum BaseTransferItemAction {
    // macOS: DataPackage.RequestedOperation has no pasteboard equivalent. Cut adds this marker to the file URLs;
    // any later copy, here or in another app, clears the pasteboard and with it the marker.
    static let cutType = NSPasteboard.PasteboardType("local.mac-explorer.cut")

    // macOS: WinUI DataPackage storage items -> NSPasteboard file URLs.
    static func copy(_ paths: [String], move: Bool = false, to pasteboard: NSPasteboard = .general) throws {
        guard !paths.isEmpty else { return }
        pasteboard.clearContents()
        let urls = paths.map { NSURL(fileURLWithPath: $0) }
        guard pasteboard.writeObjects(urls), !move || pasteboard.setData(Data(), forType: cutType) else {
            throw CocoaError(.fileWriteUnknown)
        }
    }
}
