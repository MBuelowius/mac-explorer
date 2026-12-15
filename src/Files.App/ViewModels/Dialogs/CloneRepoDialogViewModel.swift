// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Foundation

@MainActor
final class CloneRepoDialogViewModel {
    private let service: any IVersionControlService
    var repoUrl: String
    private(set) var repoName: String
    let workingDirectory: String

    var canCloneRepo: Bool {
        let repoInfo = service.getRepoInfo(repoUrl)
        guard !repoInfo.repoUrl.isEmpty else { return false }
        repoName = repoInfo.repoName
        return true
    }

    init(_ repoUrl: String, _ directory: String, service: any IVersionControlService) {
        self.service = service
        let repoInfo = service.getRepoInfo(repoUrl)
        self.repoUrl = repoInfo.repoUrl
        repoName = repoInfo.repoName
        workingDirectory = directory
    }

    func doCloneRepo() async {
        let targetDirectory = (workingDirectory as NSString).appendingPathComponent(repoName)
        await service.cloneRepoAsync(repoUrl, repoName, targetDirectory)
    }
}
