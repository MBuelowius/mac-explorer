// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

public final class MacOSFile: MacOSStorable, IMacOSFile, @unchecked Sendable {
    // macOS: IShellItem.BindToHandler streams -> Foundation FileHandle.
    @concurrent
    public func openStreamAsync(_ access: FileAccess) async throws -> FileHandle {
        try Task.checkCancellation()
        switch access {
        case .read: return try FileHandle(forReadingFrom: url)
        case .write: return try FileHandle(forWritingTo: url)
        case .readWrite: return try FileHandle(forUpdating: url)
        }
    }
}
