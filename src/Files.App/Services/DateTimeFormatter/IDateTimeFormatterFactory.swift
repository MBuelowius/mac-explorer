// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IDateTimeFormatterFactory {
    func getDateTimeFormatter(_ format: DateTimeFormats) -> any IDateTimeFormatter
}
