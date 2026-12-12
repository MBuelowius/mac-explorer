// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

public enum DateExtensions {
    // macOS: COM FILETIME conversion -> Foundation Date for timestamps read from Windows metadata.
    public static func toDateTime(low: UInt32, high: UInt32) -> Date {
        let ticks = (UInt64(high) << 32) | UInt64(low)
        let validTicks = ticks <= 2_650_467_743_999_999_999 ? ticks : UInt64(UInt32.max)
        return Date(timeIntervalSince1970: Double(validTicks) / 10_000_000 - 11_644_473_600)
    }
}
