// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Combine

@MainActor
protocol IWindowContext: AnyObject {
    var propertyChanged: PassthroughSubject<String, Never> { get }
    var window: NSWindow? { get set }
    var isCompactOverlay: Bool { get }
    var isFullScreen: Bool { get }
    var isRunningAsAdmin: Bool { get }
    var canDragAndDrop: Bool { get }
    var settingsFileURL: URL? { get }
    var openNewWindowHandler: (@MainActor (String?) async -> Void)? { get set }
    var canOpenNewWindow: Bool { get }
    var canShowDialog: Bool { get }
    func setCompactOverlay(_ enabled: Bool)
    func toggleFullScreen()
    func openNewWindow(_ path: String?) async
}
