// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit

@MainActor
protocol ToolbarCustomizationDialog: AnyObject {
    func show(_ window: NSWindow?) async throws
}
