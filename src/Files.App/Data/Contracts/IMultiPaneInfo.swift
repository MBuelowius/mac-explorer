// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IMultiPaneInfo: AnyObject {
    var paneHolder: (any IShellPanesPage)? { get }
}
