// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol NavigationHelpers: AnyObject {
    func openSelectedItemsAsync(_ paths: [String], withApplicationPicker: Bool) async throws
}
