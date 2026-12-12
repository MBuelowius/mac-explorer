// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

protocol ICreateFileWithStream {
    func createFileAsync(_ contents: FileHandle, desiredName: String, overwrite: Bool) async throws -> any BaseStorageFile
}
