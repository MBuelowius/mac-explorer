// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
class AbstractDateTimeFormatter: IDateTimeFormatter {
    let name: String

    init(name: String) {
        self.name = name.getLocalizedResource()
    }

    func toShortLabel(_ date: Date) -> String { format(date, template: "yMd jm") }
    func toLongLabel(_ date: Date) -> String { toShortLabel(date) }

    func toTimeSpanLabel(_ date: Date, _ unit: GroupByDateUnit) -> any ITimeSpanLabel {
        toTimeSpanLabel(date, unit, now: .now, calendar: .current)
    }

    // macOS: .NET culture and WinUI date glyphs -> Foundation calendars and SF Symbols.
    func toTimeSpanLabel(_ date: Date, _ unit: GroupByDateUnit, now: Date, calendar: Calendar) -> any ITimeSpanLabel {
        var calendar = calendar
        calendar.minimumDaysInFirstWeek = 7
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)
        let lastWeek = calendar.date(byAdding: .weekOfYear, value: -1, to: today)
        let lastMonth = calendar.date(byAdding: .month, value: -1, to: today)
        let lastYear = calendar.date(byAdding: .year, value: -1, to: today)
        let year = calendar.component(.year, from: date)
        let month = calendar.component(.month, from: date)

        switch day {
        case _ where day > today: return Label("Future", "calendar.badge.clock", 1_000_000_006)
        case today: return Label("Today", "calendar", 1_000_000_005)
        case _ where day == yesterday: return Label("Yesterday", "calendar", 1_000_000_004)
        case _ where unit == .day:
            return Label(text: format(date, template: "EEEEyMMMMd", calendar: calendar), glyph: "calendar",
                         index: year * 10_000 + month * 100 + calendar.component(.day, from: date))
        case _ where calendar.isDate(day, equalTo: today, toGranularity: .weekOfYear):
            return Label("EarlierThisWeek", "calendar", 1_000_000_003)
        case _ where lastWeek.map({ calendar.isDate(day, equalTo: $0, toGranularity: .weekOfYear) }) == true:
            return Label("LastWeek", "calendar", 1_000_000_002)
        case _ where calendar.isDate(day, equalTo: today, toGranularity: .month):
            return Label("EarlierThisMonth", "calendar", 1_000_000_001)
        case _ where lastMonth.map({ calendar.isDate(day, equalTo: $0, toGranularity: .month) }) == true:
            return Label("LastMonth", "calendar", 1_000_000_000)
        case _ where unit == .month:
            return Label(text: format(date, template: "yMMMM", calendar: calendar), glyph: "calendar",
                         index: year * 10_000 + month * 100)
        case _ where calendar.isDate(day, equalTo: today, toGranularity: .year):
            return Label("EarlierThisYear", "calendar", 10_000_001)
        case _ where lastYear.map({ calendar.isDate(day, equalTo: $0, toGranularity: .year) }) == true:
            return Label("LastYear", "calendar", 10_000_000)
        default:
            return Label(text: "YearN".getLocalizedResource().replacingOccurrences(of: "{0}", with: String(year)),
                         glyph: "calendar", index: year)
        }
    }

    func format(_ date: Date, template: String, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter.string(from: date)
    }

    func isValid(_ date: Date) -> Bool {
        (1602..<9999).contains(Calendar(identifier: .gregorian).component(.year, from: date))
    }

    private struct Label: ITimeSpanLabel {
        let text: String
        let glyph: String
        let index: Int

        init(text: String, glyph: String, index: Int) {
            self.text = text
            self.glyph = glyph
            self.index = index
        }

        init(_ key: String, _ glyph: String, _ index: Int) {
            self.init(text: key.getLocalizedResource(), glyph: glyph, index: index)
        }
    }
}
