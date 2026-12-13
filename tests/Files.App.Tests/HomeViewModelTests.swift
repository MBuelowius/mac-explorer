// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

@MainActor
struct HomeViewModelTests {
    @Test func widgetVisibilityUsesSettingsInUpstreamOrder() {
        let directory = FileManager.default.temporaryDirectory.appending(component: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
        let settings = host.getRequiredService(IGeneralSettingsService.self)
        let home = HomeViewModel(settings: settings)

        #expect(home.widgetKinds == [.quickAccess, .drives, .networkLocations, .recentFiles])
        settings.showQuickAccessWidget = false
        settings.showFileTagsWidget = true
        settings.showNetworkLocationsWidget = false
        #expect(home.widgetKinds == [.drives, .fileTags, .recentFiles])

        home.toggleWidget(.quickAccess)
        #expect(settings.showQuickAccessWidget)
        #expect(home.widgetKinds == [.quickAccess, .drives, .fileTags, .recentFiles])
    }
}
