// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol DetailsLayoutPage: AnyObject {
    func autoFitColumns(_ page: any IShellPage) async throws
    func customizeColumnsAsync(_ page: any IShellPage) async throws
}
