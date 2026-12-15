// Copyright (c) Files Community
// Licensed under the MIT License.

import Observation

@MainActor
@Observable
final class HashInfoItem {
    let algorithm: String
    var hashValue: String?
    var isCalculating = false
    var isCalculated = false
    var isEnabled = false

    init(algorithm: String) {
        self.algorithm = algorithm
    }
}
