// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

@MainActor
protocol ShareItemHelpers: AnyObject {
    func shareItemsAsync(_ items: [ListedItem], in page: any IShellPage, from anchor: NSView?) async throws
}
