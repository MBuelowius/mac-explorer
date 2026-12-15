// Copyright (c) Files Community
// Licensed under the MIT License.

import Foundation

// macOS: LibGit2Sharp's ChangeKind, limited to what `git status` reports.
enum ChangeKind: Sendable {
    case unmodified, added, deleted, modified, untracked, ignored, conflicted
}

struct GitItemModel: Sendable {
    var status: ChangeKind?
    var statusHumanized: String?
    var lastCommitDate: Date?
    var lastCommitMessage: String?
    var lastCommitAuthor: String?
    var lastCommitSha: String?
    var path: String?
}
