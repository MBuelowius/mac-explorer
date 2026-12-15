// Copyright (c) Files Community
// Licensed under the MIT License.

@MainActor
final class GitHubLoginDialogViewModel {
    let userCode: String
    let loginUrl: String
    var changed: (() -> Void)?
    var subtitle: String { didSet { changed?() } }
    var loginConfirmed = false { didSet { changed?() } }

    init(_ userCode: String, _ subtitle: String, _ loginUrl: String) {
        self.userCode = userCode
        self.subtitle = subtitle
        self.loginUrl = loginUrl
    }
}
