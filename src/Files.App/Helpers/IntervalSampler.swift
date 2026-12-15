// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

// A value type so the progress model can keep it inside its lock; `now` is passed in so tests can drive the clock.
struct IntervalSampler: Sendable {
    private let sampleInterval: TimeInterval
    private var nextRecordPoint: Date

    init(milliseconds: Int, now: Date) {
        sampleInterval = TimeInterval(milliseconds) / 1000
        nextRecordPoint = now + sampleInterval
    }

    mutating func checkNow(_ now: Date) -> Bool {
        guard now >= nextRecordPoint else { return false }
        nextRecordPoint = now + sampleInterval
        return true
    }
}
