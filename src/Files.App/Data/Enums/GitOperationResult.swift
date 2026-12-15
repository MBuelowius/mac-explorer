// Copyright (c) Files Community
// Licensed under the MIT License.

enum GitOperationResult: Sendable {
    case success
    case authorizationError
    case uncommittedChangesError
    case genericError
}
