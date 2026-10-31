import Foundation

enum DateTimeFormat: String, CaseIterable {
    case application, system, universal

    static let preferenceKey = "dateTimeFormat"

    init(defaults: UserDefaults) {
        self = defaults.string(forKey: Self.preferenceKey).flatMap(Self.init(rawValue:)) ?? .application
    }

    var title: String {
        switch self {
        case .application: "Application"
        case .system: "System"
        case .universal: "Universal"
        }
    }
}

@MainActor
struct DateLabelSnapshot {
    let format: DateTimeFormat
    let now: Date
    fileprivate let renderer: DateLabelRenderer

    func longString(from date: Date) -> String {
        let year = renderer.calendar.component(.year, from: date)
        guard year > 1601, year < 9999 else { return "" }
        switch format {
        case .system: return renderer.system.string(from: date)
        case .universal: return renderer.universal.string(from: date)
        case .application:
            let absolute = renderer.full.string(from: date) + " " + renderer.shortTime.string(from: date)
            let elapsed = now.timeIntervalSince(date)
            return elapsed >= 0 && elapsed < 7 * 86_400 ? absolute + " " + string(from: date) : absolute
        }
    }

    func string(from date: Date) -> String {
        let year = renderer.calendar.component(.year, from: date)
        guard year > 1601, year < 9999 else { return "" }
        switch format {
        case .system: return renderer.system.string(from: date)
        case .universal: return renderer.universal.string(from: date)
        case .application:
            let elapsed = now.timeIntervalSince(date)
            guard elapsed >= 0, elapsed < 7 * 86_400 else { return renderer.full.string(from: date) }
            if elapsed < 1 { return renderer.namedRelative.localizedString(from: DateComponents(second: 0)) }
            let component: DateComponents
            if elapsed >= 86_400 { component = DateComponents(day: -Int(elapsed / 86_400)) }
            else if elapsed >= 3_600 { component = DateComponents(hour: -Int(elapsed / 3_600)) }
            else if elapsed >= 60 { component = DateComponents(minute: -Int(elapsed / 60)) }
            else { component = DateComponents(second: -Int(elapsed)) }
            return renderer.relative.localizedString(from: component)
        }
    }
}

@MainActor
final class DateLabelRenderer {
    fileprivate let calendar: Calendar
    fileprivate let full: DateFormatter
    fileprivate let shortTime: DateFormatter
    fileprivate let system: DateFormatter
    fileprivate let universal: DateFormatter
    fileprivate let relative: RelativeDateTimeFormatter
    fileprivate let namedRelative: RelativeDateTimeFormatter

    init(locale: Locale = .current, timeZone: TimeZone = .current) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        self.calendar = calendar
        full = DateFormatter()
        full.locale = locale
        full.timeZone = timeZone
        full.dateStyle = .full
        full.timeStyle = .none
        shortTime = DateFormatter()
        shortTime.locale = locale
        shortTime.timeZone = timeZone
        shortTime.dateStyle = .none
        shortTime.timeStyle = .short
        system = DateFormatter()
        system.locale = locale
        system.timeZone = timeZone
        system.dateStyle = .short
        system.timeStyle = .short
        system.doesRelativeDateFormatting = false
        universal = DateFormatter()
        universal.locale = Locale(identifier: "en_US_POSIX")
        universal.calendar = calendar
        universal.timeZone = timeZone
        universal.dateFormat = "yyyy-MM-dd HH:mm:ss"
        relative = RelativeDateTimeFormatter()
        relative.locale = locale
        relative.dateTimeStyle = .numeric
        relative.unitsStyle = .full
        namedRelative = RelativeDateTimeFormatter()
        namedRelative.locale = locale
        namedRelative.dateTimeStyle = .named
        namedRelative.unitsStyle = .full
    }

    func snapshot(format: DateTimeFormat, now: Date) -> DateLabelSnapshot {
        DateLabelSnapshot(format: format, now: now, renderer: self)
    }
}
