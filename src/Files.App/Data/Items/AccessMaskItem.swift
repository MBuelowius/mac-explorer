// Copyright (c) Files Community
// Licensed under the MIT License.

// macOS: upstream never lets an entry be edited (AccessControlEntry.IsEditable is always false), so the toggle and
// IsEditable are not ported.
@MainActor
struct AccessMaskItem {
    let accessMaskName: String
    let accessMask: AccessMaskFlags
    private let ace: AccessControlEntry

    init(_ ace: AccessControlEntry, _ accessMask: AccessMaskFlags, _ accessMaskName: String) {
        self.ace = ace
        self.accessMask = accessMask
        self.accessMaskName = accessMaskName
    }

    var isEnabled: Bool { ace.accessMaskFlags.contains(accessMask) }
}
