// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Darwin

// macOS: WIN32_ERROR results -> errno values (0 on success); a SID string -> a membership UUID string.
@MainActor
protocol IStorageSecurityService: AnyObject {
    func setOwner(_ path: String, _ sid: String) -> Bool
    func getAcl(_ path: String, _ isFolder: Bool) -> (error: Int32, acl: AccessControlList)
    func canWriteAcl(_ path: String, _ isFolder: Bool) -> Bool
    func addAce(_ path: String, _ isFolder: Bool, _ sid: String) -> Int32
    func deleteAce(_ path: String, _ aceIndex: Int) -> Int32
    // macOS: POSIX permissions have no Windows counterpart; bits are the r, w and x bits of one class.
    func setPosixPermissions(_ path: String, _ posixClass: AccessControlEntry.PosixClass, _ bits: mode_t) -> Int32
}
