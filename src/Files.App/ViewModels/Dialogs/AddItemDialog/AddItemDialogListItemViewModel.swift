// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit

struct AddItemDialogListItemViewModel {
    var header: String?
    var subHeader: String?
    // macOS: a Segoe Fluent glyph -> an SF Symbol name.
    var glyph: String?
    var icon: NSImage?
    var itemResult: AddItemDialogResultModel?
}
