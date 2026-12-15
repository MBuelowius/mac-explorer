// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IFilesystemHelpers: AnyObject {
    func deleteItemsAsync(_ paths: [String], confirmationPolicy: DeleteConfirmationPolicies,
                          permanently: Bool, in page: any IShellPage) async throws
    @discardableResult
    func copyItemsAsync(_ source: [String], _ destination: [String], showDialog: Bool) async throws -> ReturnResult
    @discardableResult
    func moveItemsAsync(_ source: [String], _ destination: [String], showDialog: Bool, recordHistory: Bool) async throws -> ReturnResult
}
