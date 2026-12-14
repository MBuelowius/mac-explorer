// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
final class ListedTagViewModel {
    var tag: TagViewModel
    var isEditing = false
    var isNameValid = true
    var canCommit = false
    var newName: String?
    var newColor: String

    init(_ tag: TagViewModel) {
        self.tag = tag
        newColor = tag.color
    }
}
