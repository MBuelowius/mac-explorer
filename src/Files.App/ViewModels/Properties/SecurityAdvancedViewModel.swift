// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Observation

// macOS: upstream repeats the security page's loading, add and remove code; this subclass reuses it and adds the
// owner change and its own access-denied message.
@MainActor
@Observable
final class SecurityAdvancedViewModel: SecurityViewModel {
    private(set) var isChangingOwner = false

    var isOwnerDisplayed: Bool { !isChangingOwner && accessControlList.owner.isValid }

    override func errorMessage(_ error: Int32) -> String {
        error == EACCES || error == EPERM
            ? "SecurityRequireReadPermissions".getLocalizedResource() + "\n\n" + "SecuritySuggestToTakeOwnership".getLocalizedResource()
            : "SecurityUnableToDisplayPermissions".getLocalizedResource() + "\n\n" + String(cString: strerror(error))
    }

    func changeOwner() async {
        guard let sid = await openObjectPicker() else { return }
        isChangingOwner = true
        let setOwnerResult = storageSecurityService.setOwner(path, sid)
        isChangingOwner = false
        guard setOwnerResult else {
            setPermissionChangeError("SecurityFailedToChangeOwner".getLocalizedResource(), errno)
            return
        }
        clearPermissionChangeError()
        // Reload
        loadAccessControlEntry()
    }
}
