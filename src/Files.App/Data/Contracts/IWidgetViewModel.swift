// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IWidgetViewModel: AnyObject, Sendable {
    func refreshWidgetAsync() async
}
