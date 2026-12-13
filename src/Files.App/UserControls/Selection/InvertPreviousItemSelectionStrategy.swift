// Copyright (c) Files Community
// Licensed under the MIT License.

struct InvertPreviousItemSelectionStrategy: ItemSelectionStrategy {
    func selection(previous: Set<String>, intersecting: Set<String>) -> Set<String> {
        previous.symmetricDifference(intersecting)
    }
}
