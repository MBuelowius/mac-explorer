import Foundation
import Testing
@testable import MacExplorer

extension AppKitWindowTests {
@Suite @MainActor
struct DateLongLabelTests {
    let locale = Locale(identifier: "en_US")
    let zone = TimeZone(identifier: "Asia/Kolkata")!
    let date = Date(timeIntervalSince1970: 1_500_000_000)

    @Test(arguments: [(0.0, "now"), (5.0, "5 seconds ago"), (60.0, "1 minute ago"),
                      (3_600.0, "1 hour ago"), (86_400.0, "1 day ago"), (604_799.0, "6 days ago")])
    func recentApplicationAppendsRelativeToFullDateAndShortTime(elapsed: Double, relative: String) {
        let renderer = DateLabelRenderer(locale: locale, timeZone: zone)
        let snapshot = renderer.snapshot(format: .application, now: date.addingTimeInterval(elapsed))
        let full = DateFormatter()
        full.locale = locale; full.timeZone = zone; full.dateStyle = .full
        let time = DateFormatter()
        time.locale = locale; time.timeZone = zone; time.timeStyle = .short
        #expect(snapshot.longString(from: date) == full.string(from: date) + " " + time.string(from: date) + " " + relative)
        #expect(snapshot.string(from: date) == relative)
    }

    @Test(arguments: [604_800.0, 604_801.0, -1.0, -86_400.0])
    func exactSevenDaysOlderAndFutureHaveNoRelative(elapsed: Double) {
        let renderer = DateLabelRenderer(locale: locale, timeZone: zone)
        let snapshot = renderer.snapshot(format: .application, now: date.addingTimeInterval(elapsed))
        let full = DateFormatter()
        full.locale = locale; full.timeZone = zone; full.dateStyle = .full
        let time = DateFormatter()
        time.locale = locale; time.timeZone = zone; time.timeStyle = .short
        #expect(snapshot.longString(from: date) == full.string(from: date) + " " + time.string(from: date))
        #expect(snapshot.string(from: date) == full.string(from: date))
    }

    @Test func systemAndUniversalUseSharedShortProjectionAndLocalTime() {
        let renderer = DateLabelRenderer(locale: locale, timeZone: zone)
        let system = DateFormatter()
        system.locale = locale; system.timeZone = zone; system.dateStyle = .short; system.timeStyle = .short
        let snapshot = renderer.snapshot(format: .system, now: date)
        #expect(snapshot.longString(from: date) == system.string(from: date))
        #expect(snapshot.string(from: date) == system.string(from: date))
        let universal = renderer.snapshot(format: .universal, now: date)
        #expect(universal.longString(from: date) == "2017-07-14 08:10:00")
        #expect(universal.string(from: date) == "2017-07-14 08:10:00")
    }

    @Test(arguments: [1600, 1601, 9999, 10000])
    func invalidYearsStayBlank(year: Int) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let invalid = try #require(calendar.date(from: DateComponents(year: year, month: 6, day: 1)))
        let renderer = DateLabelRenderer(locale: locale, timeZone: zone)
        for format in DateTimeFormat.allCases {
            let snapshot = renderer.snapshot(format: format, now: date)
            #expect(snapshot.longString(from: invalid).isEmpty)
            #expect(snapshot.string(from: invalid).isEmpty)
        }
    }

    @Test func snapshotFreezesNowAndFormatAcrossOtherProjections() {
        let renderer = DateLabelRenderer(locale: locale, timeZone: zone)
        let snapshot = renderer.snapshot(format: .application, now: date.addingTimeInterval(59))
        let original = snapshot.longString(from: date)
        #expect(original.hasSuffix("59 seconds ago"))
        #expect(renderer.snapshot(format: .application, now: date.addingTimeInterval(61)).longString(from: date).hasSuffix("1 minute ago"))
        _ = renderer.snapshot(format: .universal, now: date.addingTimeInterval(700_000)).longString(from: date)
        #expect(snapshot.longString(from: date) == original)
        #expect(snapshot.string(from: date) == "59 seconds ago")
    }
}
}
