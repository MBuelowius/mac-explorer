import AppKit
import Testing
@testable import MacExplorer

extension AppKitWindowTests {
@Suite @MainActor
struct DateFormatTests {
    let locale = Locale(identifier: "en_US")
    let zone = TimeZone(secondsFromGMT: 0)!
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func missingAndInvalidPreferencesFallBackWithoutRewriting() throws {
        let name = "DateFormat-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(DateTimeFormat.allCases.map(\.rawValue) == ["application", "system", "universal"])
        #expect(DateTimeFormat(defaults: defaults) == .application)
        #expect(defaults.object(forKey: DateTimeFormat.preferenceKey) == nil)
        let invalidValues: [Any] = ["custom", "user", "System", "", 2, true]
        for invalid in invalidValues {
            defaults.set(invalid, forKey: DateTimeFormat.preferenceKey)
            let before = defaults.object(forKey: DateTimeFormat.preferenceKey) as? NSObject
            #expect(DateTimeFormat(defaults: defaults) == .application)
            #expect(defaults.object(forKey: DateTimeFormat.preferenceKey) as? NSObject == before)
        }
        for format in DateTimeFormat.allCases {
            defaults.set(format.rawValue, forKey: DateTimeFormat.preferenceKey)
            #expect(DateTimeFormat(defaults: defaults) == format)
        }
    }

    @Test(arguments: [(0.0, "now"), (0.999, "now"), (1.0, "1 second ago"), (1.999, "1 second ago"),
                      (2.0, "2 seconds ago"), (59.999, "59 seconds ago"), (60.0, "1 minute ago"),
                      (119.999, "1 minute ago"), (120.0, "2 minutes ago"), (3_599.999, "59 minutes ago"),
                      (3_600.0, "1 hour ago"), (7_199.999, "1 hour ago"), (7_200.0, "2 hours ago"),
                      (86_399.999, "23 hours ago"), (86_400.0, "1 day ago"), (172_799.999, "1 day ago"),
                      (172_800.0, "2 days ago"), (604_799.999, "6 days ago")])
    func applicationUsesElapsedComponentAtEveryBoundary(_ seconds: Double, _ expected: String) {
        let snapshot = DateLabelRenderer(locale: locale, timeZone: zone).snapshot(format: .application, now: now)
        #expect(snapshot.string(from: now.addingTimeInterval(-seconds)) == expected)
    }

    @Test(arguments: [604_800.0, 604_800.001, -0.001, -86_400])
    func sevenDaysAndFutureUseFullLocalDate(_ seconds: Double) {
        let date = now.addingTimeInterval(-seconds)
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = zone
        formatter.dateStyle = .full
        let snapshot = DateLabelRenderer(locale: locale, timeZone: zone).snapshot(format: .application, now: now)
        #expect(snapshot.string(from: date) == formatter.string(from: date))
    }

    @Test(arguments: [1600, 1601, 1602, 9998, 9999, 10000])
    func sentinelYearsAreBlankForAllFormats(_ year: Int) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let date = try #require(calendar.date(from: DateComponents(year: year, month: 6, day: 1)))
        let renderer = DateLabelRenderer(locale: locale, timeZone: zone)
        for format in DateTimeFormat.allCases {
            let text = renderer.snapshot(format: format, now: now).string(from: date)
            #expect(text.isEmpty == (year <= 1601 || year >= 9999))
        }
    }

    @Test(arguments: ["en_US", "de_DE", "ar_EG", "th_TH"])
    func systemUsesShortLocalDateAndTimeWhileUniversalUsesASCII(_ identifier: String) throws {
        let locale = Locale(identifier: identifier)
        let zone = try #require(TimeZone(identifier: "Asia/Kolkata"))
        let date = Date(timeIntervalSince1970: 1_500_000_000)
        let renderer = DateLabelRenderer(locale: locale, timeZone: zone)
        let system = DateFormatter()
        system.locale = locale
        system.timeZone = zone
        system.dateStyle = .short
        system.timeStyle = .short
        system.doesRelativeDateFormatting = false
        #expect(renderer.snapshot(format: .system, now: date).string(from: date) == system.string(from: date))
        #expect(renderer.snapshot(format: .universal, now: date).string(from: date) == "2017-07-14 08:10:00")
        #expect(renderer.snapshot(format: .system, now: date.addingTimeInterval(60)).string(from: date) == system.string(from: date))
    }

    @Test(arguments: ["2026-03-29T10:00:00Z", "2026-10-25T11:00:00Z"])
    func dayThresholdUses24ElapsedHoursAcrossDST(_ text: String) throws {
        let now = try #require(ISO8601DateFormatter().date(from: text))
        let zone = try #require(TimeZone(identifier: "Europe/Berlin"))
        let snapshot = DateLabelRenderer(locale: locale, timeZone: zone).snapshot(format: .application, now: now)
        let relative = RelativeDateTimeFormatter()
        relative.locale = locale
        relative.dateTimeStyle = .numeric
        relative.unitsStyle = .full
        #expect(snapshot.string(from: now.addingTimeInterval(-86_399)) == relative.localizedString(from: DateComponents(hour: -23)))
        #expect(snapshot.string(from: now.addingTimeInterval(-86_400)) == relative.localizedString(from: DateComponents(day: -1)))
        #expect(snapshot.string(from: now.addingTimeInterval(-172_800)) == relative.localizedString(from: DateComponents(day: -2)))
    }

    @Test func snapshotsFreezeFormatAndNow() {
        let renderer = DateLabelRenderer(locale: locale, timeZone: zone)
        let date = now.addingTimeInterval(-59)
        let frozen = renderer.snapshot(format: .application, now: now)
        let original = frozen.string(from: date)
        let later = renderer.snapshot(format: .application, now: now.addingTimeInterval(2))
        #expect(later.string(from: date) != original)
        _ = renderer.snapshot(format: .universal, now: now.addingTimeInterval(600))
        #expect(frozen.string(from: date) == original)
    }
}
}
