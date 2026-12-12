// Copyright (c) Files Community
// Licensed under the MIT License.

import Combine
import Foundation
import Observation

@Observable
final class UserDateTimeFormatter: IDateTimeFormatter {
    private var formatter: any IDateTimeFormatter
    @ObservationIgnored private var subscription: AnyCancellable?

    init(settings: any IGeneralSettingsService, factory: any IDateTimeFormatterFactory) {
        formatter = factory.getDateTimeFormatter(settings.dateTimeFormat)
        subscription = settings.propertyChanged.sink { [weak self, weak settings] key in
            guard key == "DateTimeFormat", let settings else { return }
            self?.formatter = factory.getDateTimeFormatter(settings.dateTimeFormat)
        }
    }

    var name: String { formatter.name }
    func toShortLabel(_ date: Date) -> String { formatter.toShortLabel(date) }
    func toLongLabel(_ date: Date) -> String { formatter.toLongLabel(date) }
    func toTimeSpanLabel(_ date: Date, _ unit: GroupByDateUnit) -> any ITimeSpanLabel {
        formatter.toTimeSpanLabel(date, unit)
    }
}
