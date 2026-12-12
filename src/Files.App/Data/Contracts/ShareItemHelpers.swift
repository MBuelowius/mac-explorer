// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol ShareItemHelpers: AnyObject {
    func shareItemsAsync(_ items: [ListedItem], in page: any IShellPage) async throws
}
