// Copyright (c) Files Community
// SPDX-License-Identifier: MPL-2.0

import Combine

// Decouples the app from one version control backend.
@MainActor
protocol IVersionControlService: AnyObject {
    func getGitRepositoryPath(_ path: String?, root: String?) -> String?
    func getOriginRepositoryName(_ path: String?) async -> String
    func getBranchNames(_ path: String?) async -> [BranchItem]
    func getRepositoryHead(_ path: String?) async -> BranchItem?
    // Unlike getRepositoryHead, skips tracking details, for hot paths that only ask whether a valid HEAD exists.
    func getRepositoryHeadName(_ path: String?) async -> String?
    func checkout(_ repositoryPath: String?, _ branch: String?) async -> Bool
    func createNewBranchAsync(_ repositoryPath: String, _ activeBranch: String) async
    func deleteBranchAsync(_ repositoryPath: String?, _ activeBranch: String?, _ branchToDelete: String?) async
    func validateBranchNameForRepository(_ branchName: String, _ repositoryPath: String) -> Bool
    func fetchOriginAsync(_ repositoryPath: String?, reportProgress: Bool) async
    func pullOriginAsync(_ repositoryPath: String?) async
    func pushToOriginAsync(_ repositoryPath: String?, _ branchName: String?) async
    func requireGitAuthenticationAsync() async
    func isRepositoryEx(_ path: String?) -> String?
    // macOS: one call per folder in place of one per item with an open LibGit2Sharp Repository, since each git query
    // here is a process.
    func getGitInformationForItems(_ repositoryPath: String, _ paths: [String], getStatus: Bool, getCommit: Bool) async
        -> [String: GitItemModel]
    func removeSavedCredentials()
    func getSavedCredentials() -> String
    func initializeRepositoryAsync(_ path: String?) async
    func getRepoInfo(_ url: String) -> (repoUrl: String, repoName: String)
    func isValidRepoUrl(_ url: String) -> Bool
    func cloneRepoAsync(_ repoUrl: String, _ repoName: String, _ targetDirectory: String) async
    var isExecutingGitAction: Bool { get }
    var isExecutingGitActionChanged: PassthroughSubject<Void, Never> { get }
    var gitFetchCompleted: PassthroughSubject<Void, Never> { get }
}
