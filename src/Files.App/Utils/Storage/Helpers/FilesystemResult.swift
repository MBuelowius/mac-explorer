// Copyright (c) Files Community
// Licensed under the MIT License.

struct FilesystemResult<Value> {
    let result: Value?
    let errorCode: FileSystemStatusCode
    var isSuccess: Bool { errorCode == .success }
}
