// Copyright (c) Files Community
// Licensed under the MIT License.

struct ExtendPreviousItemSelectionStrategy: ItemSelectionStrategy {
    func selection(previous: Set<String>, intersecting: Set<String>) -> Set<String> {
        previous.union(intersecting)
    }
}
