// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol FilePropertiesHelpers: AnyObject {
    func openPropertiesWindow(_ page: any IShellPage) async throws
}
