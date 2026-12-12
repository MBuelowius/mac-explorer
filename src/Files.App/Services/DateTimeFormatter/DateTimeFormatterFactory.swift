// Copyright (c) Files Community
// Licensed under the MIT License.

struct DateTimeFormatterFactory: IDateTimeFormatterFactory {
    func getDateTimeFormatter(_ format: DateTimeFormats) -> any IDateTimeFormatter {
        switch format {
        case .application: ApplicationDateTimeFormatter()
        case .system: SystemDateTimeFormatter()
        case .universal: UniversalDateTimeFormatter()
        }
    }
}
