// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

// macOS: upstream passes a CancellationTokenSource for the loads a page starts. Each page here owns the Task that
// loads it and cancels that Task in dispose(), which the window calls when it closes.
@MainActor
final class PropertiesPageNavigationParameter {
    let parameter: Any
    let appInstance: any IShellPage
    weak var window: NSWindow?

    init(parameter: Any, appInstance: any IShellPage, window: NSWindow?) {
        self.parameter = parameter
        self.appInstance = appInstance
        self.window = window
    }
}
