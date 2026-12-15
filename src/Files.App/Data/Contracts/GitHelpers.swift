// Copyright (c) Files Community
// Licensed under the MIT License.

// Upstream's static GitHelpers forwards to the version control service and still holds sync, which the
// IVersionControlService abstraction has not taken over yet.
@MainActor
protocol GitHelpers: IVersionControlService {
    func syncOriginAsync(_ repositoryPath: String?, _ branchName: String?) async
}
