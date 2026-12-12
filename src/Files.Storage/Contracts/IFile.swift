// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

public enum FileAccess: Sendable {
    case read, write, readWrite
}

public protocol IFile: IStorable {
    func openStreamAsync(_ access: FileAccess) async throws -> FileHandle
}

public protocol IChildFile: IFile, IStorableChild {}
