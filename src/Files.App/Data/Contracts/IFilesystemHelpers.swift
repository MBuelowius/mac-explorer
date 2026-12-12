// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IFilesystemHelpers: AnyObject {
    func deleteItemsAsync(_ paths: [String], confirmationPolicy: DeleteConfirmationPolicies,
                          permanently: Bool, in page: any IShellPage) async throws
}
