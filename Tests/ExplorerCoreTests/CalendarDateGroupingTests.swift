import Foundation
import Testing
@testable import ExplorerCore

private let dateGroupLocale = Locale(identifier: "en_US")

private func dateGroupCalendar(_ zone: String = "UTC", firstWeekday: Int = 2) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.locale = dateGroupLocale
    calendar.timeZone = TimeZone(identifier: zone)!
    calendar.firstWeekday = firstWeekday
    return calendar
}

private func groupDate(_ year: Int, _ month: Int, _ day: Int, hour: Int = 12, calendar: Calendar = dateGroupCalendar()) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
}

@Test(arguments: FileGroupDateUnit.allCases)
func calendarUnitsKeepExactRecentAndFutureRanks(_ unit: FileGroupDateUnit) {
    let engine = CalendarDateGrouping(now: groupDate(2026, 10, 28), calendar: dateGroupCalendar(), locale: dateGroupLocale)
    for (date, title, rank) in [
        (groupDate(2026, 10, 29, hour: 0), "Future", 1_000_000_006),
        (groupDate(2026, 10, 28, hour: 23), "Today", 1_000_000_005),
        (groupDate(2026, 10, 27, hour: 0), "Yesterday", 1_000_000_004)
    ] {
        #expect(engine.label(for: date, unit: unit) == DateGroupingLabel(title: title, rank: rank))
    }
}

@Test(arguments: [FileGroupDateUnit.year, .month])
func yearAndMonthKeepPinnedWeekAndMonthPrecedence(_ unit: FileGroupDateUnit) {
    let engine = CalendarDateGrouping(now: groupDate(2026, 10, 28), calendar: dateGroupCalendar(), locale: dateGroupLocale)
    for (date, title, rank) in [
        (groupDate(2026, 10, 26), "Earlier this week", 1_000_000_003),
        (groupDate(2026, 10, 20), "Last week", 1_000_000_002),
        (groupDate(2026, 10, 1), "Earlier this month", 1_000_000_001),
        (groupDate(2026, 9, 15), "Last month", 1_000_000_000)
    ] {
        #expect(engine.label(for: date, unit: unit) == DateGroupingLabel(title: title, rank: rank))
    }
}

@Test func yearUsesPinnedYearRanksInsteadOfTheRetiredOlderBucket() {
    let engine = CalendarDateGrouping(now: groupDate(2026, 10, 28), calendar: dateGroupCalendar(), locale: dateGroupLocale)
    #expect(engine.label(for: groupDate(2026, 8, 15), unit: .year) == DateGroupingLabel(title: "Earlier this year", rank: 10_000_001))
    #expect(engine.label(for: groupDate(2025, 3, 1), unit: .year) == DateGroupingLabel(title: "Last year", rank: 10_000_000))
    #expect(engine.label(for: groupDate(2024, 3, 1), unit: .year) == DateGroupingLabel(title: "Year 2024", rank: 2024))
}

@Test(arguments: ["en_US", "en_GB", "de_DE"])
func calendarLabelsUseLocalizedFullDatesAndMonthYears(_ identifier: String) {
    let engine = CalendarDateGrouping(now: groupDate(2026, 10, 28), calendar: dateGroupCalendar(), locale: Locale(identifier: identifier))
    let date = groupDate(2026, 8, 4)
    let fullDates = ["en_US": "Tuesday, August 4, 2026", "en_GB": "Tuesday, 4 August 2026", "de_DE": "Dienstag, 4. August 2026"]
    #expect(engine.label(for: date, unit: .day) == DateGroupingLabel(title: fullDates[identifier]!, rank: 20_260_804))
    #expect(engine.label(for: date, unit: .month) == DateGroupingLabel(title: "August 2026", rank: 20_260_800))
}

@Test func dayBypassesWeekMonthAndYearRelativeLabels() {
    let engine = CalendarDateGrouping(now: groupDate(2026, 10, 28), calendar: dateGroupCalendar(), locale: dateGroupLocale)
    for (date, rank) in [(groupDate(2026, 10, 26), 20_261_026), (groupDate(2026, 10, 20), 20_261_020),
                         (groupDate(2026, 10, 1), 20_261_001), (groupDate(2026, 9, 15), 20_260_915),
                         (groupDate(2025, 1, 1), 20_250_101)] {
        #expect(engine.label(for: date, unit: .day).rank == rank)
    }
}

@Test func weekLabelsCrossMonthsAndYearsBeforeMonthOrYearLabels() {
    let calendar = dateGroupCalendar()
    let january = CalendarDateGrouping(now: groupDate(2026, 1, 2), calendar: calendar, locale: dateGroupLocale)
    #expect(january.label(for: groupDate(2025, 12, 31), unit: .year).title == "Earlier this week")
    #expect(january.label(for: groupDate(2025, 12, 26), unit: .month).title == "Last week")
    #expect(january.label(for: groupDate(2025, 12, 1), unit: .year).title == "Last month")
    #expect(january.label(for: groupDate(2025, 11, 1), unit: .year).title == "Last year")
    let march = CalendarDateGrouping(now: groupDate(2024, 3, 1), calendar: calendar, locale: dateGroupLocale)
    #expect(march.label(for: groupDate(2024, 2, 28), unit: .month).title == "Earlier this week")
    #expect(march.label(for: groupDate(2024, 2, 1), unit: .month).title == "Last month")
}

@Test func firstFullWeekPreservesCultureFirstWeekdayAndRejectsOtherYearCollisions() {
    let monday = dateGroupCalendar(firstWeekday: 2)
    let sunday = dateGroupCalendar(firstWeekday: 1)
    let now = groupDate(2026, 1, 7)
    let boundary = groupDate(2026, 1, 4)
    #expect(CalendarDateGrouping(now: now, calendar: monday, locale: dateGroupLocale).label(for: boundary, unit: .year).title == "Last week")
    #expect(CalendarDateGrouping(now: now, calendar: sunday, locale: dateGroupLocale).label(for: boundary, unit: .year).title == "Earlier this week")
    let newYear = CalendarDateGrouping(now: groupDate(2026, 1, 1), calendar: monday, locale: dateGroupLocale)
    #expect(newYear.label(for: groupDate(2025, 12, 28), unit: .year).title == "Last week")
    #expect(newYear.label(for: groupDate(2025, 1, 2), unit: .year).title == "Last year")
}

@Test(arguments: ["America/Los_Angeles", "Europe/Berlin"])
func localDateComparisonsUseTheInjectedTimeZone(_ zone: String) {
    let calendar = dateGroupCalendar(zone)
    let now = groupDate(2026, 10, 28, hour: 0, calendar: calendar)
    let engine = CalendarDateGrouping(now: now, calendar: calendar, locale: dateGroupLocale)
    #expect(engine.label(for: now.addingTimeInterval(-1), unit: .day).title == "Yesterday")
    #expect(engine.label(for: now.addingTimeInterval(23 * 3600), unit: .day).title == "Today")
    #expect(engine.label(for: groupDate(2026, 10, 29, hour: 0, calendar: calendar), unit: .year).title == "Future")
}

@Test(arguments: [true, false])
func daylightSavingKeepsElapsedDaysSeparateFromLocalDateBoundaries(_ spring: Bool) {
    let calendar = dateGroupCalendar("America/Los_Angeles")
    let now = groupDate(2024, spring ? 3 : 11, spring ? 11 : 4, hour: 0, calendar: calendar)
    let yesterday = calendar.date(byAdding: .day, value: -1, to: now)!
    let priorWeek = calendar.date(byAdding: .day, value: -7, to: now)!
    let engine = CalendarDateGrouping(now: now, calendar: calendar, locale: dateGroupLocale)
    #expect(now.timeIntervalSince(yesterday) == (spring ? 23 : 25) * 3600)
    #expect(engine.elapsedDays(since: yesterday) == (spring ? 0 : 1))
    #expect(engine.elapsedDays(since: priorWeek) == (spring ? 6 : 7))
    #expect(engine.elapsedDays(since: now.addingTimeInterval(23 * 3600)) == 0)
    for unit in FileGroupDateUnit.allCases {
        #expect(engine.label(for: yesterday, unit: unit).title == "Yesterday")
    }
    #expect(engine.label(for: priorWeek, unit: .year).title == "Last week")
}

@Test func nonGregorianCultureFormatsDatesButKeepsDateTimeOffsetGregorianRanks() {
    var calendar = Calendar(identifier: .buddhist)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    calendar.firstWeekday = 2
    let engine = CalendarDateGrouping(now: groupDate(2026, 10, 28), calendar: calendar, locale: Locale(identifier: "th_TH"))
    let label = engine.label(for: groupDate(2024, 8, 4), unit: .day)
    #expect(label.rank == 20_240_804)
    #expect(label.title.contains("2567"))
    #expect(engine.label(for: groupDate(2024, 8, 4), unit: .year).rank == 2024)
}

@Test(arguments: FileGroupDateUnit.allCases, FileGroupDirection.allCases)
func calendarSectionsKeepIndependentItemOrderFolderPartitionAndBothDateFields(_ unit: FileGroupDateUnit, _ direction: FileGroupDirection) throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let old = groupDate(2024, 8, 4), recent = groupDate(2025, 7, 1), now = groupDate(2026, 10, 28)
    let urls = try [fixture.file("item10.txt"), fixture.folder("Folder"), fixture.file("item2.txt"), fixture.file("recent.txt")]
    let entries = try urls.enumerated().map { index, url in
        // Setting an older modification date can clamp birth time; set birth time last.
        try FileManager.default.setAttributes([.modificationDate: index == 3 ? old : recent], ofItemAtPath: url.path)
        try FileManager.default.setAttributes([.creationDate: index == 3 ? recent : old], ofItemAtPath: url.path)
        let entry = try FileEntry(url: url)
        try #require(entry.created == (index == 3 ? recent : old))
        try #require(entry.modified == (index == 3 ? old : recent))
        return entry
    }
    for ascending in [true, false] {
        var options = BrowseOptions()
        options.ascending = ascending
        let arranged = options.arrange(entries)
        let expectedNames = ["Folder"] + (ascending ? ["item2.txt", "item10.txt"] : ["item10.txt", "item2.txt"])
        for grouping in [FileGrouping.dateModified, .dateCreated] {
            let groups = grouping.sections(in: arranged, direction: direction, dateUnit: unit, now: now, calendar: dateGroupCalendar(), locale: dateGroupLocale)
            let oldSection = direction == .ascending ? 0 : 1
            let partition = grouping == .dateCreated ? oldSection : 1 - oldSection
            #expect(groups[partition].indexes.map { arranged[$0].name } == expectedNames)
            #expect(groups[1 - partition].indexes.map { arranged[$0].name } == ["recent.txt"])
            #expect(groups.flatMap(\.indexes).sorted() == Array(arranged.indices))
            #expect(groups.allSatisfy { $0.indexes == $0.indexes.sorted() })
            #expect(options.arrange(entries) == arranged)
        }
    }
}

@Test(arguments: [FileGroupDateUnit.month, .day], FileGroupDirection.allCases)
func monthAndDaySectionsUseNumericCalendarOrderRatherThanAlphabeticLabels(_ unit: FileGroupDateUnit, _ direction: FileGroupDirection) throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let dates = [groupDate(2024, 2, 4), groupDate(2024, 1, 4), groupDate(2023, 12, 4), groupDate(2024, 1, 3)]
    let entries = try dates.enumerated().map { index, date in
        let url = try fixture.file("numeric\(index).txt")
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        return try FileEntry(url: url)
    }
    let groups = FileGrouping.dateModified.sections(in: entries, direction: direction, dateUnit: unit, now: groupDate(2026, 10, 28), calendar: dateGroupCalendar(), locale: dateGroupLocale)
    let ascending = unit == .month ? [[2], [1, 3], [0]] : [[2], [3], [1], [0]]
    #expect(groups.map(\.indexes) == (direction == .ascending ? ascending : Array(ascending.reversed())))
}

@Test func allYearRanksSortNumericallyInBothDirectionsAndDefaultToYear() throws {
    let fixture = try Fixture(); defer { fixture.cleanup() }
    let dates = [groupDate(2026, 10, 29), groupDate(2026, 10, 28), groupDate(2026, 10, 27),
                 groupDate(2026, 10, 26), groupDate(2026, 10, 20), groupDate(2026, 10, 1),
                 groupDate(2026, 9, 1), groupDate(2026, 8, 1), groupDate(2025, 8, 1), groupDate(2024, 8, 1)]
    let entries = try dates.enumerated().map { index, date in
        let url = try fixture.file("rank\(index).txt")
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        return try FileEntry(url: url)
    }
    let expected = ["Future", "Today", "Yesterday", "Earlier this week", "Last week", "Earlier this month", "Last month", "Earlier this year", "Last year", "Year 2024"]
    for direction in FileGroupDirection.allCases {
        let groups = FileGrouping.dateModified.sections(in: entries, direction: direction, now: dates[1], calendar: dateGroupCalendar(), locale: dateGroupLocale)
        #expect(groups.map(\.title) == (direction == .descending ? expected : Array(expected.reversed())))
        #expect(groups.map(\.indexes) == (direction == .descending ? Array(entries.indices) : Array(entries.indices.reversed())).map { [$0] })
        #expect(groups == FileGrouping.dateModified.sections(in: entries, direction: direction, dateUnit: .year, now: dates[1], calendar: dateGroupCalendar(), locale: dateGroupLocale))
    }
}

@Test func dateUnitRawValuesAndLegacyOptionalSessionFieldsRoundTripIndependently() throws {
    #expect(FileGroupDateUnit.allCases.map(\.rawValue) == ["year", "month", "day"])
    let old = SavedTab(path: "/primary", options: BrowseOptions(), icons: true, companionPath: "/secondary")
    let data = try JSONEncoder().encode(old)
    let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(object["groupDateUnit"] == nil)
    #expect(object["companionGroupDateUnit"] == nil)
    let decoded = try JSONDecoder().decode(SavedTab.self, from: data)
    #expect(FileGroupDateUnit.restoring(decoded.groupDateUnit) == .year)
    #expect(FileGroupDateUnit.restoring(decoded.companionGroupDateUnit) == .year)
    for unit in FileGroupDateUnit.allCases {
        var saved = decoded
        saved.groupDateUnit = unit.rawValue
        saved.companionGroupDateUnit = unit == .day ? "month" : "day"
        let restored = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(saved))
        #expect(restored.groupDateUnit == saved.groupDateUnit)
        #expect(restored.companionGroupDateUnit == saved.companionGroupDateUnit)
        #expect(restored.options == old.options)
    }
}

@Test(arguments: ["unknown", "week", "Year", ""])
func invalidUnitStringsAdoptYear(_ raw: String) {
    #expect(FileGroupDateUnit.restoring(raw) == .year)
}

@Test func malformedOptionalUnitJSONKeepsTheValidSessionAndThreeBoolTolerance() throws {
    let saved = SavedTab(path: "/primary", options: BrowseOptions(), icons: true, companionPath: "/secondary", groupDirection: "descending", companionGroupDirection: "ascending")
    let data = try JSONEncoder().encode(saved)
    let original = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let invalidValues: [Any] = [NSNull(), 42, true, ["day"], ["unit": "day"]]
    for invalid in invalidValues {
        var object = original
        object["groupDateUnit"] = invalid
        object["companionGroupDateUnit"] = "month"
        object["isSelected"] = "bad"
        object["isActive"] = 42
        object["isMiniaturized"] = [true]
        let restored = try JSONDecoder().decode(SavedTab.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(restored.path == "/primary")
        #expect(restored.options == saved.options)
        #expect(restored.groupDirection == "descending")
        #expect(restored.companionGroupDirection == "ascending")
        #expect(FileGroupDateUnit.restoring(restored.groupDateUnit) == .year)
        #expect(restored.companionGroupDateUnit == "month")
        #expect(restored.isSelected == nil && restored.isActive == nil && restored.isMiniaturized == nil)
        object["groupDateUnit"] = "day"
        object["companionGroupDateUnit"] = invalid
        let companionInvalid = try JSONDecoder().decode(SavedTab.self, from: JSONSerialization.data(withJSONObject: object))
        #expect(companionInvalid.groupDateUnit == "day")
        #expect(FileGroupDateUnit.restoring(companionInvalid.companionGroupDateUnit) == .year)
    }
    for key in ["options", "icons", "groupDirection", "paneVertical"] {
        var object = original
        object[key] = ["malformed"]
        let malformed = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(SavedTab.self, from: malformed) }
    }
}
