// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IFilesystemHelpers: AnyObject {
    func deleteItemsAsync(_ paths: [String], confirmationPolicy: DeleteConfirmationPolicies,
                          permanently: Bool, in page: any IShellPage) async throws
    func copyItemsAsync(_ source: [String], _ destination: [String]) async throws
    func moveItemsAsync(_ source: [String], _ destination: [String]) async throws
}
