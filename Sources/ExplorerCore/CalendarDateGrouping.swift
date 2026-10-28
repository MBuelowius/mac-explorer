import Foundation

public enum FileGroupDateUnit: String, CaseIterable, Codable, Sendable {
    case year, month, day

    public static func restoring(_ rawValue: String?) -> Self {
        rawValue.flatMap(Self.init(rawValue:)) ?? .year
    }
}

struct DateGroupingLabel: Equatable {
    let title: String
    let rank: Int
}

// Hand port of Files 37506839, AbstractDateTimeFormatter.cs:17-59.
struct CalendarDateGrouping {
    let now: Date
    let locale: Locale
    private let dates: Calendar
    private let weeks: Calendar
    private let formatter: DateFormatter

    init(now: Date, calendar: Calendar, locale: Locale) {
        self.now = now
        self.locale = locale
        // DateTimeOffset's Year/Month/Day are Gregorian even when the culture calendar isn't.
        var dates = Calendar(identifier: .gregorian)
        dates.timeZone = calendar.timeZone
        self.dates = dates
        var weeks = calendar
        // .NET FirstFullWeek uses the culture's first weekday, with all seven days required.
        weeks.minimumDaysInFirstWeek = 7
        self.weeks = weeks
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        self.formatter = formatter
    }

    func elapsedDays(since date: Date) -> Int {
        // TimeSpan.Days truncates elapsed 24-hour periods, including across DST changes.
        Int(now.timeIntervalSince(date) / 86_400)
    }

    func label(for date: Date, unit: FileGroupDateUnit) -> DateGroupingLabel {
        let today = dates.startOfDay(for: now)
        let day = dates.startOfDay(for: date)
        if day > today { return relative("Future", rank: 1_000_000_006) }
        if day == today { return relative("Today", rank: 1_000_000_005) }
        if day == dates.date(byAdding: .day, value: -1, to: today)! {
            return relative("Yesterday", rank: 1_000_000_004)
        }
        let parts = dates.dateComponents([.year, .month, .day], from: date)
        let year = parts.year!, month = parts.month!, dayOfMonth = parts.day!
        if unit == .day {
            formatter.dateStyle = .full
            formatter.timeStyle = .none
            return DateGroupingLabel(title: formatter.string(from: date), rank: year * 10_000 + month * 100 + dayOfMonth)
        }
        let elapsed = elapsedDays(since: date)
        let week = weeks.component(.weekOfYear, from: date)
        if elapsed <= 7 && weeks.component(.weekOfYear, from: now) == week {
            return relative("Earlier this week", rank: 1_000_000_003)
        }
        let lastWeek = dates.date(byAdding: .day, value: -7, to: now)!
        if elapsed <= 14 && weeks.component(.weekOfYear, from: lastWeek) == week {
            return relative("Last week", rank: 1_000_000_002)
        }
        let current = dates.dateComponents([.year, .month], from: now)
        if year == current.year && month == current.month {
            return relative("Earlier this month", rank: 1_000_000_001)
        }
        let previous = dates.dateComponents([.year, .month], from: dates.date(byAdding: .month, value: -1, to: now)!)
        if year == previous.year && month == previous.month {
            return relative("Last month", rank: 1_000_000_000)
        }
        if unit == .month {
            formatter.setLocalizedDateFormatFromTemplate("yMMMM")
            return DateGroupingLabel(title: formatter.string(from: date), rank: year * 10_000 + month * 100)
        }
        if year == current.year { return relative("Earlier this year", rank: 10_000_001) }
        if year == current.year! - 1 { return relative("Last year", rank: 10_000_000) }
        // Upstream YearN is "Year {0}"; localize its number without digit grouping.
        let number = NumberFormatter()
        number.locale = locale
        number.numberStyle = .decimal
        number.usesGroupingSeparator = false
        let title = String(format: NSLocalizedString("Year %@", comment: "Calendar group for an older year"), locale: locale, number.string(from: NSNumber(value: year))!)
        return DateGroupingLabel(title: title, rank: year)
    }

    private func relative(_ title: String, rank: Int) -> DateGroupingLabel {
        DateGroupingLabel(title: NSLocalizedString(title, comment: "Relative calendar date group"), rank: rank)
    }
}
