// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

struct DynamicDialogButtons: OptionSet {
    let rawValue: Int

    static let primary = DynamicDialogButtons(rawValue: 1)
    static let secondary = DynamicDialogButtons(rawValue: 2)
    static let cancel = DynamicDialogButtons(rawValue: 4)
    static let none = DynamicDialogButtons(rawValue: 8)
}
