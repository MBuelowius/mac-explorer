// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Darwin

// macOS: the Windows access mask bits are kept, and each maps one to one to an extended ACL permission (acl_perm_t).
struct AccessMaskFlags: OptionSet, Sendable, Hashable {
    let rawValue: UInt32

    init(rawValue: UInt32) {
        self.rawValue = rawValue
    }

    static let null: AccessMaskFlags = []
    static let readData = AccessMaskFlags(rawValue: 1)
    static let listDirectory = readData
    static let writeData = AccessMaskFlags(rawValue: 2)
    static let createFiles = writeData
    static let appendData = AccessMaskFlags(rawValue: 4)
    static let createDirectories = appendData
    static let readExtendedAttributes = AccessMaskFlags(rawValue: 8)
    static let writeExtendedAttributes = AccessMaskFlags(rawValue: 16)
    static let executeFile = AccessMaskFlags(rawValue: 32)
    static let traverse = executeFile
    static let deleteSubdirectoriesAndFiles = AccessMaskFlags(rawValue: 64)
    static let readAttributes = AccessMaskFlags(rawValue: 128)
    static let writeAttributes = AccessMaskFlags(rawValue: 256)
    static let write = AccessMaskFlags(rawValue: 278)
    static let delete = AccessMaskFlags(rawValue: 65536)
    static let readPermissions = AccessMaskFlags(rawValue: 131072)
    static let read = AccessMaskFlags(rawValue: 131209)
    static let readAndExecute = AccessMaskFlags(rawValue: 131241)
    static let modify = AccessMaskFlags(rawValue: 197055)
    static let changePermissions = AccessMaskFlags(rawValue: 262144)
    static let takeOwnership = AccessMaskFlags(rawValue: 524288)
    static let synchronize = AccessMaskFlags(rawValue: 1048576)
    static let fullControl = AccessMaskFlags(rawValue: 2032127)

    static let aclPermissions: [(AccessMaskFlags, acl_perm_t)] = [
        (.readData, ACL_READ_DATA), (.writeData, ACL_WRITE_DATA), (.appendData, ACL_APPEND_DATA),
        (.readExtendedAttributes, ACL_READ_EXTATTRIBUTES), (.writeExtendedAttributes, ACL_WRITE_EXTATTRIBUTES),
        (.executeFile, ACL_EXECUTE), (.deleteSubdirectoriesAndFiles, ACL_DELETE_CHILD),
        (.readAttributes, ACL_READ_ATTRIBUTES), (.writeAttributes, ACL_WRITE_ATTRIBUTES), (.delete, ACL_DELETE),
        (.readPermissions, ACL_READ_SECURITY), (.changePermissions, ACL_WRITE_SECURITY),
        (.takeOwnership, ACL_CHANGE_OWNER), (.synchronize, ACL_SYNCHRONIZE)
    ]

    // macOS: POSIX permission bits for the owner, group or everyone -> the access they grant.
    init(posix bits: mode_t) {
        self = []
        if bits & 4 != 0 { formUnion(.read) }
        if bits & 2 != 0 { formUnion(.write) }
        if bits & 1 != 0 { formUnion(.executeFile) }
    }
}
