// Copyright (c) Files Community
// Licensed under the MIT License.

import Observation

@MainActor
@Observable
final class AccessControlList {
    let owner: AccessControlPrincipal
    // macOS: the POSIX group owner, which Windows does not have.
    let group: AccessControlPrincipal
    let isValid: Bool
    var accessControlEntries: [AccessControlEntry] = []

    init(owner: AccessControlPrincipal = .init(""), group: AccessControlPrincipal = .init(""), isValid: Bool = false) {
        self.owner = owner
        self.group = group
        self.isValid = isValid
    }
}
