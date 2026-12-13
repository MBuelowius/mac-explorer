// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol DetailsLayoutPageCommands: AnyObject {
    func autoFitColumns(_ page: any IShellPage) async throws
    func customizeColumnsAsync(_ page: any IShellPage) async throws
}
