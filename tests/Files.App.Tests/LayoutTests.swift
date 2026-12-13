// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

struct LayoutTests {
    @Test func rectangleSelectionAppliesModifiersToTheInitialSelection() {
        let previous: Set<String> = ["One", "Two"]
        let intersecting: Set<String> = ["Two", "Three"]
        #expect(ExtendPreviousItemSelectionStrategy().selection(previous: previous, intersecting: intersecting) == ["One", "Two", "Three"])
        #expect(InvertPreviousItemSelectionStrategy().selection(previous: previous, intersecting: intersecting) == ["One", "Three"])
        #expect(IgnorePreviousItemSelectionStrategy().selection(previous: previous, intersecting: intersecting) == intersecting)
        #expect(InvertPreviousItemSelectionStrategy().selection(previous: previous, intersecting: []) == previous)
    }

    @MainActor
    @Test func detailsColumnsHonorStoredOrderVisibilityAndLocation() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let ioc = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
        let settings = ioc.getRequiredService(ILayoutSettingsService.self)
        let ids = DetailsLayoutColumnIds.self
        settings.columnOrder = [ids.icon, ids.name, ids.size, ids.dateModified, ids.size, "Unsupported"]
        settings.showDateColumn = false
        settings.showDateCreatedColumn = true
        let visible = DetailsLayoutPage.columnDefinitions(settings: settings, pageType: .folder).map(\.id)
        #expect(visible.first == ids.icon)
        #expect(visible.contains(ids.name))
        #expect(visible.filter { $0 == ids.size }.count == 1)
        #expect(visible.contains(ids.dateCreated))
        #expect(!visible.contains(ids.dateModified))
        #expect(!visible.contains(ids.path))
        #expect(DetailsLayoutPage.columnDefinitions(settings: settings, pageType: .searchResults).contains { $0.id == ids.path })
    }
}
