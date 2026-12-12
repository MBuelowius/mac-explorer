// Copyright (c) Files Community
// Licensed under the MIT License.

extension FileSystemStatusCode {
    func toStatus() -> ReturnResult {
        switch self {
        case .success: .success
        case .unauthorized, .inUse: .accessUnauthorized
        case .notFound: .integrityCheckFailed
        case .notAFolder, .notAFile: .badArgumentException
        case .inProgress: .inProgress
        default: .failed
        }
    }
}
