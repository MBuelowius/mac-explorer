// Copyright (c) Files Community
// Licensed under the MIT License.

import Collaboration
import Darwin
import Foundation

// macOS: Windows security descriptors and their DACL -> the POSIX owner, group and mode plus the extended ACL that
// acl(3) reads and writes.
@MainActor
final class StorageSecurityService: IStorageSecurityService {
    // macOS: a picked group changes the group owner, the only owner a group can be on macOS.
    func setOwner(_ path: String, _ sid: String) -> Bool {
        guard let uuid = UUID(uuidString: sid), let identity = CBIdentity(uniqueIdentifier: uuid, authority: .default()) else { return false }
        if let user = identity as? CBUserIdentity { return chown(path, user.posixUID, gid_t.max) == 0 }
        if let group = identity as? CBGroupIdentity { return chown(path, uid_t.max, group.posixGID) == 0 }
        return false
    }

    func getAcl(_ path: String, _ isFolder: Bool) -> (error: Int32, acl: AccessControlList) {
        var info = stat()
        guard stat(path, &info) == 0 else { return (errno, AccessControlList()) }
        let acl = acl_get_file(path, ACL_TYPE_EXTENDED)
        // No extended ACL is ENOENT, which leaves only the POSIX entries.
        if acl == nil, errno != ENOENT { return (errno, AccessControlList()) }
        defer { acl_free(UnsafeMutableRawPointer(acl)) }

        let owner = AccessControlPrincipal(uid: info.st_uid)
        let group = AccessControlPrincipal(gid: info.st_gid)
        let list = AccessControlList(owner: owner, group: group, isValid: true)
        var entryId = ACL_FIRST_ENTRY.rawValue
        var entry: acl_entry_t?
        while let acl, acl_get_entry(acl, entryId, &entry) == 0, let entry {
            entryId = ACL_NEXT_ENTRY.rawValue
            list.accessControlEntries.append(Self.accessControlEntry(entry, isFolder))
        }
        let posix: [(AccessControlEntry.PosixClass, AccessControlPrincipal, mode_t)] = [
            (.owner, owner, (info.st_mode >> 6) & 7), (.group, group, (info.st_mode >> 3) & 7),
            (.everyone, AccessControlPrincipal(gid: 12), info.st_mode & 7)
        ]
        for (posixClass, principal, bits) in posix {
            list.accessControlEntries.append(AccessControlEntry(
                isFolder: isFolder, ownerSid: "", type: .allow, accessMaskFlags: AccessMaskFlags(posix: bits),
                isInherited: false, inheritanceFlags: .none, posixClass: posixClass, principal: principal))
        }
        return (0, list)
    }

    private static func accessControlEntry(_ entry: acl_entry_t, _ isFolder: Bool) -> AccessControlEntry {
        var tag = acl_tag_t(0)
        acl_get_tag_type(entry, &tag)
        var sid = ""
        if let qualifier = acl_get_qualifier(entry) {
            sid = UUID(uuid: qualifier.load(as: uuid_t.self)).uuidString
            acl_free(qualifier)
        }
        var permset: acl_permset_t?
        acl_get_permset(entry, &permset)
        var mask = AccessMaskFlags.null
        for (flag, perm) in AccessMaskFlags.aclPermissions where acl_get_perm_np(permset, perm) == 1 { mask.formUnion(flag) }
        var flagset: acl_flagset_t?
        acl_get_flagset_np(UnsafeMutableRawPointer(entry), &flagset)
        var flags = AccessControlEntryFlags.none
        for (flag, aclFlag) in AccessControlEntryFlags.aclFlags where acl_get_flag_np(flagset, aclFlag) == 1 { flags.formUnion(flag) }
        return AccessControlEntry(isFolder: isFolder, ownerSid: sid, type: tag == ACL_EXTENDED_DENY ? .deny : .allow,
                                  accessMaskFlags: mask, isInherited: flags.contains(.inherited), inheritanceFlags: flags)
    }

    // macOS: Windows checks for WRITE_DAC access; changing an ACL or mode needs the owner or root, unless an ACL
    // grants write-security, which this does not look for.
    func canWriteAcl(_ path: String, _ isFolder: Bool) -> Bool {
        var info = stat()
        return stat(path, &info) == 0 && (info.st_uid == geteuid() || geteuid() == 0)
    }

    func addAce(_ path: String, _ isFolder: Bool, _ sid: String) -> Int32 {
        guard let uuid = UUID(uuidString: sid) else { return EINVAL }
        let ace = AccessControlEntry.getDefault(isFolder, sid)
        return Self.updateAcl(path) { acl in
            var entry: acl_entry_t?
            guard acl_create_entry_np(&acl, &entry, ACL_FIRST_ENTRY.rawValue) == 0, let entry else { return false }
            acl_set_tag_type(entry, ACL_EXTENDED_ALLOW)
            var bytes = uuid.uuid
            acl_set_qualifier(entry, &bytes)
            var permset: acl_permset_t?
            acl_get_permset(entry, &permset)
            acl_clear_perms(permset)
            for (flag, perm) in AccessMaskFlags.aclPermissions where ace.accessMaskFlags.contains(flag) { acl_add_perm(permset, perm) }
            acl_set_permset(entry, permset)
            var flagset: acl_flagset_t?
            acl_get_flagset_np(UnsafeMutableRawPointer(entry), &flagset)
            for (flag, aclFlag) in AccessControlEntryFlags.aclFlags where ace.accessControlEntryFlags.contains(flag) {
                acl_add_flag_np(flagset, aclFlag)
            }
            acl_set_flagset_np(UnsafeMutableRawPointer(entry), flagset)
            return true
        }
    }

    func deleteAce(_ path: String, _ aceIndex: Int) -> Int32 {
        Self.updateAcl(path) { acl in
            var entry: acl_entry_t?
            guard acl_get_entry(acl, ACL_FIRST_ENTRY.rawValue, &entry) == 0 else { return false }
            for _ in 0..<aceIndex {
                guard acl_get_entry(acl, ACL_NEXT_ENTRY.rawValue, &entry) == 0 else { return false }
            }
            return entry.map { acl_delete_entry(acl, $0) == 0 } ?? false
        }
    }

    // Reads the extended ACL (or starts an empty one), lets change edit it and writes it back; returns errno.
    private static func updateAcl(_ path: String, _ change: (inout acl_t?) -> Bool) -> Int32 {
        var acl = acl_get_file(path, ACL_TYPE_EXTENDED) ?? acl_init(1)
        defer { acl_free(UnsafeMutableRawPointer(acl)) }
        guard change(&acl) else { return errno == 0 ? EINVAL : errno }
        return acl_set_file(path, ACL_TYPE_EXTENDED, acl) == 0 ? 0 : errno
    }

    func setPosixPermissions(_ path: String, _ posixClass: AccessControlEntry.PosixClass, _ bits: mode_t) -> Int32 {
        var info = stat()
        guard stat(path, &info) == 0 else { return errno }
        let shift: mode_t = switch posixClass { case .owner: 6; case .group: 3; case .everyone: 0 }
        let mode = (info.st_mode & 0o7777 & ~(7 << shift)) | ((bits & 7) << shift)
        return chmod(path, mode) == 0 ? 0 : errno
    }
}
