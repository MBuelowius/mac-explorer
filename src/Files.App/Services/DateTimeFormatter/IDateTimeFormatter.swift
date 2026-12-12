// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

@MainActor
protocol IDateTimeFormatter {
    var name: String { get }
    func toShortLabel(_ date: Date) -> String
    func toLongLabel(_ date: Date) -> String
    func toTimeSpanLabel(_ date: Date, _ unit: GroupByDateUnit) -> any ITimeSpanLabel
}
