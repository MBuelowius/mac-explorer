// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Testing
@testable import FilesApp

@MainActor
struct CoreServicesTests {
    @Test func sortsNameSizeAndDateWithFoldersFirst() {
        func item(_ name: String, folder: Bool, size: Int64, date: TimeInterval) -> ListedItem {
            let item = ListedItem()
            item.itemNameRaw = name
            item.primaryItemAttribute = folder ? .folder : .file
            item.fileSizeBytes = size
            item.itemDateModifiedReal = Date(timeIntervalSince1970: date)
            return item
        }
        let items = [
            item("File 10", folder: false, size: 40, date: 1),
            item("Folder 10", folder: true, size: 30, date: 4),
            item("File 2", folder: false, size: 10, date: 2),
            item("Folder 2", folder: true, size: 20, date: 3)
        ]
        let expected: [(SortOption, SortDirection, [String])] = [
            (.name, .ascending, ["Folder 2", "Folder 10", "File 2", "File 10"]),
            (.size, .descending, ["Folder 10", "Folder 2", "File 10", "File 2"]),
            (.dateModified, .ascending, ["Folder 2", "Folder 10", "File 10", "File 2"])
        ]
        for (option, direction, names) in expected {
            let sorted = SortingHelper.orderFileList(items, option, direction, sortDirectoriesAlongsideFiles: false, sortFilesFirst: false)
            #expect(sorted.compactMap(\.name) == names)
        }
    }

    @Test func groupsDatesIntoBuckets() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 6, day: 18)))
        let formatter = SystemDateTimeFormatter()
        let buckets: [(Int, GroupByDateUnit, String)] = [
            (1, .year, "Future"), (0, .month, "Today"), (-1, .day, "Yesterday"),
            (-2, .month, "EarlierThisWeek"), (-6, .year, "LastWeek"),
            (-16, .month, "EarlierThisMonth"), (-30, .month, "LastMonth"),
            (-120, .year, "EarlierThisYear"), (-365, .year, "LastYear")
        ]
        var lastIndex = Int.max
        for (days, unit, key) in buckets {
            let date = try #require(calendar.date(byAdding: .day, value: days, to: now))
            let label = formatter.toTimeSpanLabel(date, unit, now: now, calendar: calendar)
            #expect(label.text == key.getLocalizedResource())
            #expect(label.index < lastIndex)
            lastIndex = label.index
        }
        let selector = try #require(GroupingHelper.getItemGroupKeySelector(.dateModified, .day))
        #expect(selector(ListedItem()) == "Unspecified".getLocalizedResource())
    }

    @Test func quickAccessPinsRoundTripThroughSettings() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let first = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
        let pins = first.getRequiredService(IQuickAccessService.self)
        #expect(pins.pinnedFolders.map { URL(fileURLWithPath: $0).lastPathComponent } ==
            ["Desktop", "Documents", "Downloads", "Music", "Pictures", "Movies"])

        let folderA = directory.appending(path: "A").path
        let folderB = directory.appending(path: "B").path
        try await pins.saveAsync([folderB])
        let second = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
        let reloaded = second.getRequiredService(IQuickAccessService.self)
        let folderC = directory.appending(path: "C").path
        try await pins.pinToSidebarAsync([folderA, folderB])
        try await reloaded.pinToSidebarAsync(folderC)
        #expect(await reloaded.getPinnedFoldersAsync() == [folderB, folderA, folderC])
        #expect(reloaded.isItemPinned(folderA))

        try await reloaded.unpinFromSidebarAsync([folderA, folderB, folderC])
        let third = AppLifecycleHelper.configureHost(ioc: Ioc(), directory: directory)
        #expect(third.getRequiredService(IQuickAccessService.self).pinnedFolders.isEmpty)
    }
}
