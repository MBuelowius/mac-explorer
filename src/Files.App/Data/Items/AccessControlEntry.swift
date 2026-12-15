// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation
import Observation

@MainActor
@Observable
final class AccessControlEntry {
    // macOS: the owner, group and everyone POSIX permissions are listed as entries after the extended ACL, the order
    // in which macOS checks them. They cannot be removed, only changed.
    enum PosixClass: Sendable { case owner, group, everyone }

    let isFolder: Bool
    var principal: AccessControlPrincipal
    let isInherited: Bool
    let posixClass: PosixClass?
    var accessControlType: AccessControlEntryType
    var accessMaskFlags: AccessMaskFlags
    var accessControlEntryFlags: AccessControlEntryFlags

    var accessControlTypeHumanized: String {
        (accessControlType == .allow ? "Allow" : "Deny").getLocalizedResource()
    }

    var accessControlTypeGlyph: String {
        accessControlType == .allow ? "checkmark" : "nosign"
    }

    var accessMaskFlagsHumanized: String {
        var accessMaskStrings: [String] = []
        if accessMaskFlags == .null { accessMaskStrings.append("None".getLocalizedResource()) }
        if accessMaskFlags.contains(.fullControl) {
            accessMaskStrings.append("SecurityFullControlLabel.Text".getLocalizedResource())
        } else if accessMaskFlags.contains(.modify) {
            accessMaskStrings.append("Modify".getLocalizedResource())
        } else if accessMaskFlags.contains(.readAndExecute) {
            accessMaskStrings.append("SecurityReadAndExecuteLabel.Text".getLocalizedResource())
        } else if accessMaskFlags.contains(.read) {
            accessMaskStrings.append("SecurityReadLabel.Text".getLocalizedResource())
        }
        if !accessMaskFlags.contains(.fullControl), !accessMaskFlags.contains(.modify), accessMaskFlags.contains(.write) {
            accessMaskStrings.append("Write".getLocalizedResource())
        }
        if specialAccess { accessMaskStrings.append("SecuritySpecialLabelText".getLocalizedResource()) }
        return accessMaskStrings.joined(separator: ", ")
    }

    var isInheritedHumanized: String { (isInherited ? "Yes" : "No").getLocalizedResource() }

    var inheritanceFlagsHumanized: String {
        var inheritanceStrings: [String] = []
        // macOS: upstream names this folder only when no inheritance flag is set; an entry applies to its own item
        // unless it is inherit-only, so this checks that flag instead.
        if !accessControlEntryFlags.contains(.inheritOnly) {
            inheritanceStrings.append("SecurityAdvancedFlagsFolderLabel".getLocalizedResource())
        }
        if accessControlEntryFlags.contains(.containerInherit) {
            inheritanceStrings.append("SecurityAdvancedFlagsSubfoldersLabel".getLocalizedResource())
        }
        if accessControlEntryFlags.contains(.objectInherit) {
            inheritanceStrings.append("SecurityAdvancedFlagsFilesLabel".getLocalizedResource())
        }
        // Capitalize the first letter
        if let first = inheritanceStrings.first { inheritanceStrings[0] = first.prefix(1).uppercased() + first.dropFirst() }
        return inheritanceStrings.joined(separator: ", ")
    }

    var accessMaskItems: [AccessMaskItem] {
        SecurityAdvancedAccessControlItemFactory.initialize(self, false, isFolder)
    }

    // Access the named permissions above do not cover.
    var specialAccess: Bool {
        var rest = accessMaskFlags.subtracting(.synchronize)
        for named in [AccessMaskFlags.fullControl, .modify, .readAndExecute, .read, .write] where accessMaskFlags.contains(named) {
            rest.subtract(named)
        }
        return !rest.isEmpty
    }

    init(isFolder: Bool, ownerSid: String, type: AccessControlEntryType, accessMaskFlags: AccessMaskFlags, isInherited: Bool,
         inheritanceFlags: AccessControlEntryFlags, posixClass: PosixClass? = nil, principal: AccessControlPrincipal? = nil) {
        self.isFolder = isFolder
        self.principal = principal ?? AccessControlPrincipal(ownerSid)
        accessControlType = type
        self.accessMaskFlags = accessMaskFlags
        self.isInherited = isInherited
        accessControlEntryFlags = inheritanceFlags
        self.posixClass = posixClass
    }

    static func getDefault(_ isFolder: Bool, _ ownerSid: String) -> AccessControlEntry {
        AccessControlEntry(isFolder: isFolder, ownerSid: ownerSid, type: .allow, accessMaskFlags: .readAndExecute, isInherited: false,
                           inheritanceFlags: isFolder ? [.containerInherit, .objectInherit] : .none)
    }
}
