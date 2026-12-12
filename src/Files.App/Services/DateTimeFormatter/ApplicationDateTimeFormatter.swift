// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

final class ApplicationDateTimeFormatter: AbstractDateTimeFormatter {
    init() { super.init(name: "Application") }

    override func toShortLabel(_ date: Date) -> String {
        guard isValid(date) else { return " " }
        let elapsed = Date.now.timeIntervalSince(date)
        guard elapsed >= 0, elapsed < 7 * 86_400 else { return format(date, template: "EEEEyMMMMd") }
        for (unit, seconds) in [("Days", 86_400.0), ("Hours", 3_600), ("Minutes", 60), ("Seconds", 1)] {
            if elapsed >= seconds {
                let count = Int(elapsed / seconds)
                let key = count == 1 ? "\(unit)Ago_Singular" : "\(unit)Ago_Plural"
                return key.getLocalizedResource().replacingOccurrences(of: "{0}", with: count.formatted())
            }
        }
        return "Now".getLocalizedResource()
    }

    override func toLongLabel(_ date: Date) -> String {
        guard isValid(date) else { return " " }
        let label = format(date, template: "EEEEyMMMMd jm")
        let elapsed = Date.now.timeIntervalSince(date)
        return (0..<(7 * 86_400)).contains(elapsed) ? "\(label) \(toShortLabel(date))" : label
    }
}
