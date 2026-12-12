// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

enum FilesystemTasks {
    // macOS: Win32 HRESULTs and .NET IO exceptions -> Foundation and POSIX filesystem errors.
    static func getErrorCode(_ error: Error) -> FileSystemStatusCode {
        switch error {
        case let error as CocoaError:
            switch error.code {
            case .fileReadNoPermission, .fileWriteNoPermission: .unauthorized
            case .fileNoSuchFile, .fileReadNoSuchFile: .notFound
            case .fileWriteFileExists: .alreadyExists
            case .fileWriteVolumeReadOnly: .readOnly
            case .fileReadTooLarge: .fileTooLarge
            default: .generic
            }
        case let error as POSIXError:
            switch error.code {
            case .EACCES, .EPERM: .unauthorized
            case .ENOENT: .notFound
            case .EEXIST: .alreadyExists
            case .EROFS: .readOnly
            case .EBUSY: .inUse
            case .ENAMETOOLONG: .nameTooLong
            case .ENOTDIR: .notAFolder
            case .EISDIR: .notAFile
            case .EFBIG: .fileTooLarge
            default: .generic
            }
        default: .generic
        }
    }

    static func wrap<Value>(_ operation: () async throws -> Value) async throws -> FilesystemResult<Value> {
        do { return FilesystemResult(result: try await operation(), errorCode: .success) }
        catch is CancellationError { throw CancellationError() }
        catch { return FilesystemResult(result: nil, errorCode: getErrorCode(error)) }
    }
}
