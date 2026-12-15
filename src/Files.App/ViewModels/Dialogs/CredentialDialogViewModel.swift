// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
final class CredentialDialogViewModel {
    var userName: String?
    var isAnonymous = false
    var passwordOnly = false
    var canBeAnonymous = false
    var isWrongPassword = false
    // macOS: DisposableArray -> String; Swift strings cannot be wiped either, so nothing is gained by bytes.
    var passwordValidator: ((String) async -> Bool)?
    private(set) var password: String?

    func primaryButtonClick(_ password: String) {
        self.password = password
    }
}
