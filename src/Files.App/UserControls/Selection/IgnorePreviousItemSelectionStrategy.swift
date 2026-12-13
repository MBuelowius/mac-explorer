// Copyright (c) Files Community
// Licensed under the MIT License.

struct IgnorePreviousItemSelectionStrategy: ItemSelectionStrategy {
    func selection(previous: Set<String>, intersecting: Set<String>) -> Set<String> {
        intersecting
    }
}
