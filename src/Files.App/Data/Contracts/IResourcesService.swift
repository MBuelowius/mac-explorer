// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import AppKit
import Combine

@MainActor
protocol IResourcesService {
    var resourcesChanged: PassthroughSubject<Void, Never> { get }
    var contentControlThemeFontFamily: String { get }
    var scrollInertiaEnabled: Bool { get }
    func color(for key: String) -> NSColor?
    func customColor(for key: String) -> NSColor?
    func applyResources()
    func setAppThemeBackgroundColor(_ color: NSColor)
    func setAppThemeAddressBarBackgroundColor(_ color: NSColor)
    func setAppThemeToolbarBackgroundColor(_ color: NSColor)
    func setAppThemeSidebarBackgroundColor(_ color: NSColor)
    func setAppThemeFileAreaBackgroundColor(_ color: NSColor)
    func setAppThemeFileAreaSecondaryBackgroundColor(_ color: NSColor)
    func setAppThemeInfoPaneBackgroundColor(_ color: NSColor)
    func setAppThemeFontFamily(_ family: String)
    func setScrollInertiaEnabled(_ enabled: Bool)
}
