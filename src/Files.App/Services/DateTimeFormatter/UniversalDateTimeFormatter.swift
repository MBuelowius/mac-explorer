// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

final class UniversalDateTimeFormatter: AbstractDateTimeFormatter {
    private let formatter = DateFormatter()

    init() {
        super.init(name: "Universal")
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
    }

    override func toShortLabel(_ date: Date) -> String {
        isValid(date) ? formatter.string(from: date) : " "
    }
}
