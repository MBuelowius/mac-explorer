// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

// macOS: window handles and out parameters -> sheets on the key window and optional results.
@MainActor
protocol ICommonDialogService: AnyObject {
    func openFileOpenDialog(pickFoldersOnly: Bool, filters: [String], defaultFolder: URL?) -> String?
    func openFileSaveDialog(pickFoldersOnly: Bool, filters: [String], defaultFolder: URL?) -> String?
    func openNetworkConnectionDialog() async -> Bool
}
