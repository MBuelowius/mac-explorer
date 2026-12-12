// Copyright (c) Files Community
// Licensed under the MIT License.

enum ReturnResult: Int, Codable, Sendable {
    case inProgress = 0
    case success = 1
    case failed = 2
    case integrityCheckFailed = 3
    case unknownException = 4
    case badArgumentException = 5
    case nullException = 6
    case accessUnauthorized = 7
    case cancelled = 8
}
