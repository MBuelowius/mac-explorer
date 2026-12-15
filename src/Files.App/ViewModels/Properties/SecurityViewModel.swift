// Copyright (c) Files Community
// Licensed under the MIT License.

import AppKit
import Collaboration
import Observation

@MainActor
@Observable
class SecurityViewModel {
    @ObservationIgnored let storageSecurityService: any IStorageSecurityService
    @ObservationIgnored let window: NSWindow?
    let path: String
    let isFolder: Bool

    private(set) var displayElements = false
    private(set) var errorMessage = ""
    var isPermissionChangeInfoBarOpen = false
    private(set) var permissionChangeInfoBarMessage = ""
    private(set) var isUnableToChangePermissionsInfoBarOpen = false
    private(set) var currentInstanceCanChangePermissions = false
    private(set) var accessControlList = AccessControlList()

    var selectedAccessControlEntry: AccessControlEntry?

    var isAddAccessControlEntryButtonEnabled: Bool { accessControlList.isValid && currentInstanceCanChangePermissions }

    // macOS: the POSIX entries are never removed, as inherited entries are not.
    var isDeleteAccessControlEntryButtonEnabled: Bool {
        isAddAccessControlEntryButtonEnabled && selectedAccessControlEntry.map { !$0.isInherited && $0.posixClass == nil } == true
    }

    var selectedItemHeaderText: String {
        guard let selectedAccessControlEntry else { return "Permissions".getLocalizedResource() }
        return "SecurityPermissionsHeaderText".getLocalizedFormatResource(selectedAccessControlEntry.principal.displayName ?? "")
    }

    init?(_ parameter: PropertiesPageNavigationParameter,
          storageSecurityService: any IStorageSecurityService = Ioc.default.getRequiredService(IStorageSecurityService.self)) {
        switch parameter.parameter {
        case let listedItem as ListedItem:
            guard let itemPath = listedItem.itemPath else { return nil }
            path = itemPath
            isFolder = listedItem.isFolder && !listedItem.isShortcut
        case let driveItem as DriveItem:
            path = driveItem.id
            isFolder = true
        default:
            return nil
        }
        window = parameter.window
        self.storageSecurityService = storageSecurityService
        loadAccessControlEntry()
    }

    func loadAccessControlEntry() {
        let (error, accessControlList) = storageSecurityService.getAcl(path, isFolder)
        self.accessControlList = accessControlList
        selectedAccessControlEntry = accessControlList.accessControlEntries.first
        displayElements = accessControlList.isValid
        if !accessControlList.isValid {
            errorMessage = errorMessage(error)
        } else {
            errorMessage = ""
            currentInstanceCanChangePermissions = storageSecurityService.canWriteAcl(path, isFolder)
            isUnableToChangePermissionsInfoBarOpen = !currentInstanceCanChangePermissions
        }
    }

    func errorMessage(_ error: Int32) -> String {
        error == EACCES || error == EPERM
            ? "SecurityRequireReadPermissions".getLocalizedResource() + "\n" + "SecurityClickAdvancedPermissions".getLocalizedResource()
            : "SecurityUnableToDisplayPermissions".getLocalizedResource()
    }

    // macOS: the Windows object picker -> CBIdentityPicker, which lists local and directory users and groups.
    func openObjectPicker() async -> String? {
        guard let window else { return nil }
        let picker = CBIdentityPicker()
        picker.allowsMultipleSelection = false
        return await withCheckedContinuation { continuation in
            picker.runModal(for: window) { response in
                continuation.resume(returning: response == .OK ? picker.identities.first?.uniqueIdentifier.uuidString : nil)
            }
        }
    }

    func addAccessControlEntry() async {
        guard let sid = await openObjectPicker() else { return }
        let result = storageSecurityService.addAce(path, isFolder, sid)
        guard result == 0 else {
            setPermissionChangeError("SecurityFailedToAddAccessControlEntry".getLocalizedResource(), result)
            return
        }
        clearPermissionChangeError()
        accessControlList.accessControlEntries.insert(AccessControlEntry.getDefault(isFolder, sid), at: 0)
    }

    func removeAccessControlEntry() {
        guard let selectedEntry = selectedAccessControlEntry,
              let index = accessControlList.accessControlEntries.firstIndex(where: { $0 === selectedEntry }) else { return }
        let result = storageSecurityService.deleteAce(path, index)
        guard result == 0 else {
            setPermissionChangeError("SecurityFailedToRemoveAccessControlEntry".getLocalizedResource(), result)
            return
        }
        clearPermissionChangeError()
        accessControlList.accessControlEntries.remove(at: index)
        selectedAccessControlEntry = accessControlList.accessControlEntries.first
    }

    // macOS: sets the r, w and x bits of a POSIX entry, as Finder's Sharing & Permissions does.
    func setPosixPermissions(_ entry: AccessControlEntry, _ bits: mode_t) {
        guard let posixClass = entry.posixClass else { return }
        let result = storageSecurityService.setPosixPermissions(path, posixClass, bits)
        guard result == 0 else {
            setPermissionChangeError("MacOS.SecurityFailedToChangePermissions".getLocalizedResource(), result)
            return
        }
        clearPermissionChangeError()
        entry.accessMaskFlags = AccessMaskFlags(posix: bits)
    }

    func setPermissionChangeError(_ message: String, _ error: Int32) {
        permissionChangeInfoBarMessage = message + "\n\n" + String(cString: strerror(error))
        isPermissionChangeInfoBarOpen = true
    }

    func clearPermissionChangeError() {
        permissionChangeInfoBarMessage = ""
        isPermissionChangeInfoBarOpen = false
    }
}
