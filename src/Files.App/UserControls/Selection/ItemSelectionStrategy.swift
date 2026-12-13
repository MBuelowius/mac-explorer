// Copyright (c) Files Community
// Licensed under the MIT License.

protocol ItemSelectionStrategy {
    func selection(previous: Set<String>, intersecting: Set<String>) -> Set<String>
}
