// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

final class SystemDateTimeFormatter: AbstractDateTimeFormatter {
    init() { super.init(name: "SystemTimeStyle") }

    override func toShortLabel(_ date: Date) -> String {
        isValid(date) ? super.toShortLabel(date) : " "
    }
}
