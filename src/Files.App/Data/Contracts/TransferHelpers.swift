// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol TransferHelpers: AnyObject {
    func executeTransferAsync(_ paths: [String], in page: any IShellPage, move: Bool) async throws
}
