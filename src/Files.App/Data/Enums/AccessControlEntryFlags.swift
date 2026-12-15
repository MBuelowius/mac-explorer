// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Darwin

// macOS: the inheritance flags map to acl_flag_t; Windows audit flags have no macOS counterpart.
struct AccessControlEntryFlags: OptionSet, Sendable {
    let rawValue: UInt32

    static let none: AccessControlEntryFlags = []
    static let objectInherit = AccessControlEntryFlags(rawValue: 0x1)
    static let containerInherit = AccessControlEntryFlags(rawValue: 0x2)
    static let noPropagateInherit = AccessControlEntryFlags(rawValue: 0x4)
    static let inheritOnly = AccessControlEntryFlags(rawValue: 0x8)
    static let inherited = AccessControlEntryFlags(rawValue: 0x10)

    static let aclFlags: [(AccessControlEntryFlags, acl_flag_t)] = [
        (.objectInherit, ACL_ENTRY_FILE_INHERIT), (.containerInherit, ACL_ENTRY_DIRECTORY_INHERIT),
        (.noPropagateInherit, ACL_ENTRY_LIMIT_INHERIT), (.inheritOnly, ACL_ENTRY_ONLY_INHERIT),
        (.inherited, ACL_ENTRY_INHERITED)
    ]
}
