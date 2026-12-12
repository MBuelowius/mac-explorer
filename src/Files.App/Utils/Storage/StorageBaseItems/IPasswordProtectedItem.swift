// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
protocol IPasswordProtectedItem: AnyObject {
    var credentials: StorageCredential? { get set }
    var passwordRequestedCallback: ((any IPasswordProtectedItem) async throws -> StorageCredential)? { get set }
}

extension IPasswordProtectedItem {
    func copyFrom(_ parent: any IPasswordProtectedItem) {
        credentials = parent.credentials
        passwordRequestedCallback = parent.passwordRequestedCallback
    }
}
